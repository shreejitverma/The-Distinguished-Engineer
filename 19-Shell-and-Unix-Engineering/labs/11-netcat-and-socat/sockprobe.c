/*
 * sockprobe: a loopback TCP peer and client for the netcat and socat lab.
 *
 *   sockprobe serve-eof PORTFILE WINDOW_MS
 *       Listen on 127.0.0.1 (ephemeral port), write "PORT\n" to PORTFILE, accept one
 *       connection, read until EOF or until WINDOW_MS pass since accept, then print one
 *       line to stdout: "peer: EOF after N bytes" or "peer: no EOF after N bytes".
 *       After EOF it replies "got N\n" and closes.
 *   sockprobe serve-banner PORTFILE
 *       Listen, accept one connection, write "hello\n", close.
 *   sockprobe serve-echo PORTFILE WINDOW_MS
 *       Listen, accept one connection, copy bytes back until EOF or WINDOW_MS, then close.
 *   sockprobe free-port
 *       Print a loopback TCP port that was unused a moment ago (bind to port 0, read it, close).
 *   sockprobe client PORT MODE HOLD_MS [DATA]
 *       Connect to 127.0.0.1:PORT, send DATA (default "hello"), then MODE is
 *       "shutdown" (shutdown(SHUT_WR)) or "keep" (no shutdown); wait up to HOLD_MS for the
 *       peer's reply or EOF and print "client: reply=<bytes>" or "client: no reply".
 *
 * Every wait is bounded by poll(2).
 */
#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

static long now_ms(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    return 0;
  }
  return ts.tv_sec * 1000L + ts.tv_nsec / 1000000L;
}

static int listen_loopback(const char *portfile) {
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  struct sockaddr_in sa;
  socklen_t len = sizeof sa;
  FILE *fp;
  int one = 1;
  if (fd < 0) {
    perror("socket");
    exit(2);
  }
  if (setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one) < 0) {
    perror("setsockopt");
    exit(2);
  }
  memset(&sa, 0, sizeof sa);
  sa.sin_family = AF_INET;
  sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  if (bind(fd, (struct sockaddr *)&sa, sizeof sa) < 0 || listen(fd, 4) < 0 ||
      getsockname(fd, (struct sockaddr *)&sa, &len) < 0) {
    perror("bind/listen");
    exit(2);
  }
  fp = fopen(portfile, "w");
  if (fp == NULL) {
    perror("portfile");
    exit(2);
  }
  fprintf(fp, "%d\n", ntohs(sa.sin_port));
  if (fclose(fp) != 0) {
    perror("portfile close");
    exit(2);
  }
  return fd;
}

static int accept_bounded(int lfd, int ms) {
  struct pollfd p = {.fd = lfd, .events = POLLIN};
  if (poll(&p, 1, ms) != 1) {
    fprintf(stderr, "peer: nobody connected within %d ms\n", ms);
    exit(3);
  }
  return accept(lfd, NULL, NULL);
}

static void write_all(int fd, const char *buf, size_t n) {
  while (n > 0) {
    ssize_t w = write(fd, buf, n);
    if (w < 0) {
      if (errno == EINTR) {
        continue;
      }
      return;
    }
    buf += w;
    n -= (size_t)w;
  }
}

static int serve(const char *mode, const char *portfile, int window_ms) {
  int lfd = listen_loopback(portfile);
  int cfd = accept_bounded(lfd, 10000);
  long start = now_ms();
  long total = 0;
  int eof = 0;
  char buf[4096];
  char line[64];
  if (cfd < 0) {
    perror("accept");
    return 2;
  }
  if (strcmp(mode, "serve-banner") == 0) {
    write_all(cfd, "hello\n", 6);
    close(cfd);
    return 0;
  }
  for (;;) {
    long left = window_ms - (now_ms() - start);
    struct pollfd p = {.fd = cfd, .events = POLLIN};
    ssize_t n;
    if (left <= 0 || poll(&p, 1, (int)left) != 1) {
      break;
    }
    n = read(cfd, buf, sizeof buf);
    if (n <= 0) {
      eof = (n == 0);
      break;
    }
    total += n;
    if (strcmp(mode, "serve-echo") == 0) {
      write_all(cfd, buf, (size_t)n);
    }
  }
  if (strcmp(mode, "serve-echo") == 0) {
    close(cfd);
    return 0;
  }
  printf("peer: %s after %ld bytes\n", eof ? "EOF" : "no EOF", total);
  fflush(stdout);
  if (eof) {
    snprintf(line, sizeof line, "got %ld\n", total);
    write_all(cfd, line, strlen(line));
  }
  close(cfd);
  return 0;
}

static int free_port(void) {
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  struct sockaddr_in sa;
  socklen_t len = sizeof sa;
  memset(&sa, 0, sizeof sa);
  sa.sin_family = AF_INET;
  sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  if (fd < 0 || bind(fd, (struct sockaddr *)&sa, sizeof sa) < 0 ||
      getsockname(fd, (struct sockaddr *)&sa, &len) < 0) {
    perror("free-port");
    return 2;
  }
  printf("%d\n", ntohs(sa.sin_port));
  close(fd);
  return 0;
}

static int client(int port, const char *mode, int hold_ms, const char *data) {
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  struct sockaddr_in sa;
  struct pollfd p;
  char buf[256];
  ssize_t n;
  memset(&sa, 0, sizeof sa);
  sa.sin_family = AF_INET;
  sa.sin_port = htons((unsigned short)port);
  sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  if (fd < 0 || connect(fd, (struct sockaddr *)&sa, sizeof sa) < 0) {
    perror("connect");
    return 2;
  }
  write_all(fd, data, strlen(data));
  if (strcmp(mode, "shutdown") == 0 && shutdown(fd, SHUT_WR) < 0) {
    perror("shutdown");
    return 2;
  }
  p.fd = fd;
  p.events = POLLIN;
  if (poll(&p, 1, hold_ms) == 1 && (n = read(fd, buf, sizeof buf - 1)) > 0) {
    buf[n] = '\0';
    if (n > 0 && buf[n - 1] == '\n') {
      buf[n - 1] = '\0';
    }
    printf("client: reply=%s\n", buf);
  } else {
    printf("client: no reply\n");
  }
  close(fd);
  return 0;
}

int main(int argc, char **argv) {
  if (argc >= 3 && strcmp(argv[1], "serve-eof") == 0 && argc == 4) {
    return serve("serve-eof", argv[2], atoi(argv[3]));
  }
  if (argc == 3 && strcmp(argv[1], "serve-banner") == 0) {
    return serve("serve-banner", argv[2], 0);
  }
  if (argc == 4 && strcmp(argv[1], "serve-echo") == 0) {
    return serve("serve-echo", argv[2], atoi(argv[3]));
  }
  if (argc == 2 && strcmp(argv[1], "free-port") == 0) {
    return free_port();
  }
  if ((argc == 5 || argc == 6) && strcmp(argv[1], "client") == 0) {
    return client(atoi(argv[2]), argv[3], atoi(argv[4]), argc == 6 ? argv[5] : "hello");
  }
  fprintf(stderr, "usage: sockprobe serve-eof|serve-echo PORTFILE MS | serve-banner PORTFILE | free-port | client PORT shutdown|keep MS [DATA]\n");
  return 64;
}
