/*
 * svc.c - a loopback "dependency" for the waiting-for-dependencies lab.
 *
 *   svc serve PORTFILE LISTEN_AFTER READY_AFTER RUN_FOR [mute]
 *   svc probe tcp|app HOST PORT TIMEOUT_MS
 *
 * serve picks an ephemeral port on 127.0.0.1 and writes the port number to PORTFILE
 * (through a temporary file and rename, so a reader never sees a partial number).
 * For LISTEN_AFTER seconds nothing is bound to the port, so a connect is refused
 * (ECONNREFUSED); after that the same port is bound again and listened on.
 * The port is released and re-bound on purpose: on macOS a connect to a socket that is
 * bound but not listening is dropped, not refused, and hangs until the connect times out.
 * (Another process could take the port in that window; bind then fails and serve exits 1.)
 * Each accepted connection is answered with "LOADING\n" until READY_AFTER seconds
 * after start and with "READY\n" afterwards.
 * With "mute" it listens but never calls accept(2), so the kernel completes the
 * handshake and the client sees an open port that never answers.
 * The server exits by itself after RUN_FOR seconds.
 *
 * probe prints one word: refused, open (tcp mode, connected), silent (app mode,
 * connected but no reply within TIMEOUT_MS), or the server's first line in lower
 * case (loading, ready).
 * Exit status: tcp mode 0 when connected; app mode 0 only for ready; 1 otherwise.
 */
#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

static double now_s(void)
{
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    return 0.0;
  }
  return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

static int write_portfile(const char *path, int port)
{
  char tmp[4096];
  FILE *fp;
  if (snprintf(tmp, sizeof tmp, "%s.tmp", path) >= (int)sizeof tmp) {
    return -1;
  }
  fp = fopen(tmp, "w");
  if (fp == NULL) {
    return -1;
  }
  if (fprintf(fp, "%d\n", port) < 0 || fclose(fp) != 0) {
    return -1;
  }
  return rename(tmp, path);
}

static int serve(char **argv)
{
  const char *portfile = argv[0];
  double listen_after = atof(argv[1]);
  double ready_after = atof(argv[2]);
  double run_for = atof(argv[3]);
  int mute = argv[4] != NULL && strcmp(argv[4], "mute") == 0;
  struct sockaddr_in addr;
  socklen_t len = sizeof addr;
  double start = now_s();
  int fd;
  int one = 1;
  int pass;

  signal(SIGPIPE, SIG_IGN);
  memset(&addr, 0, sizeof addr);
  addr.sin_family = AF_INET;
  addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  /* pass 0 reserves a port number and releases it; pass 1 binds that number again and listens */
  for (pass = 0; pass < 2; pass++) {
    fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0 || setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one) != 0) {
      return 1;
    }
    if (bind(fd, (struct sockaddr *)&addr, sizeof addr) != 0) {
      return 1;
    }
    if (pass == 0) {
      if (getsockname(fd, (struct sockaddr *)&addr, &len) != 0 || write_portfile(portfile, (int)ntohs(addr.sin_port)) != 0) {
        return 1;
      }
      close(fd);
      while (now_s() - start < listen_after) {
        usleep(20000);
      }
    }
  }
  if (listen(fd, 4) != 0) {
    return 1;
  }
  while (now_s() - start < run_for) {
    struct pollfd pfd;
    int cfd;
    const char *reply;
    if (mute) {
      usleep(50000);
      continue;
    }
    pfd.fd = fd;
    pfd.events = POLLIN;
    pfd.revents = 0;
    if (poll(&pfd, 1, 50) <= 0) {
      continue;
    }
    cfd = accept(fd, NULL, NULL);
    if (cfd < 0) {
      continue;
    }
    reply = now_s() - start >= ready_after ? "READY\n" : "LOADING\n";
    if (write(cfd, reply, strlen(reply)) < 0) {
      /* the client may already be gone; a probe that only connects never reads */
    }
    close(cfd);
  }
  return 0;
}

static int probe(char **argv)
{
  int app = strcmp(argv[0], "app") == 0;
  const char *host = argv[1];
  int port = atoi(argv[2]);
  int timeout_ms = atoi(argv[3]);
  struct sockaddr_in addr;
  struct pollfd pfd;
  char buf[64];
  ssize_t n;
  size_t i;
  int fd = socket(AF_INET, SOCK_STREAM, 0);

  if (fd < 0) {
    return 1;
  }
  memset(&addr, 0, sizeof addr);
  addr.sin_family = AF_INET;
  addr.sin_port = htons((unsigned short)port);
  if (inet_pton(AF_INET, host, &addr.sin_addr) != 1) {
    return 1;
  }
  if (connect(fd, (struct sockaddr *)&addr, sizeof addr) != 0) {
    puts(errno == ECONNREFUSED ? "refused" : "error");
    return 1;
  }
  if (!app) {
    puts("open");
    return 0;
  }
  pfd.fd = fd;
  pfd.events = POLLIN;
  pfd.revents = 0;
  if (poll(&pfd, 1, timeout_ms) <= 0) {
    puts("silent");
    return 1;
  }
  n = read(fd, buf, sizeof buf - 1);
  if (n <= 0) {
    puts("silent");
    return 1;
  }
  buf[n] = '\0';
  for (i = 0; i < (size_t)n; i++) {
    if (buf[i] == '\n') {
      buf[i] = '\0';
      break;
    }
    if (buf[i] >= 'A' && buf[i] <= 'Z') {
      buf[i] = (char)(buf[i] - 'A' + 'a');
    }
  }
  puts(buf);
  return strcmp(buf, "ready") == 0 ? 0 : 1;
}

int main(int argc, char **argv)
{
  if (argc >= 6 && strcmp(argv[1], "serve") == 0) {
    return serve(argv + 2);
  }
  if (argc == 6 && strcmp(argv[1], "probe") == 0) {
    return probe(argv + 2);
  }
  if (fputs("usage: svc serve PORTFILE LISTEN_AFTER READY_AFTER RUN_FOR [mute] | svc probe tcp|app HOST PORT TIMEOUT_MS\n", stderr) < 0) {
    return 2;
  }
  return 2;
}
