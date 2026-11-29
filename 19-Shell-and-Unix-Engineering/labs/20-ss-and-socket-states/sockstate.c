/*
 * sockstate: put loopback TCP sockets into a known state and hold them,
 * so a diagnostic tool (ss, netstat) can be pointed at something real.
 *
 *   sockstate listen BACKLOG        listener only
 *   sockstate pair                  listener + one accepted connection (ESTABLISHED x2)
 *   sockstate closewait             pair, then the client closes first
 *   sockstate timewait              pair, client closes, server closes, then exit
 *   sockstate queue BYTES           pair, client sends BYTES, server never reads
 *   sockstate stall                 pair, client writes until the kernel says EAGAIN
 *   sockstate backlog BACKLOG N     listener with BACKLOG, N non-blocking clients, nobody accepts
 *
 * Every mode prints key=value lines and a final "ready" line, then holds until
 * SIGTERM; an alarm bounds the hold to 60 seconds so nothing can linger.
 * The timewait mode exits at once: its TIME-WAIT socket belongs to the kernel.
 */
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

static void die(const char *what) {
  fprintf(stderr, "sockstate: %s: %s\n", what, strerror(errno));
  exit(1);
}

static int port_of(int fd, int peer) {
  struct sockaddr_in sa;
  socklen_t len = sizeof sa;
  int rc = peer ? getpeername(fd, (struct sockaddr *)&sa, &len)
                : getsockname(fd, (struct sockaddr *)&sa, &len);
  if (rc < 0) die(peer ? "getpeername" : "getsockname");
  return ntohs(sa.sin_port);
}

static int make_listener(int backlog) {
  struct sockaddr_in sa;
  int one = 1;
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  if (fd < 0) die("socket");
  if (setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one) < 0) die("SO_REUSEADDR");
  memset(&sa, 0, sizeof sa);
  sa.sin_family = AF_INET;
  sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  sa.sin_port = 0;
  if (bind(fd, (struct sockaddr *)&sa, sizeof sa) < 0) die("bind");
  if (listen(fd, backlog) < 0) die("listen");
  return fd;
}

static int dial(int port, int nonblock) {
  struct sockaddr_in sa;
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  if (fd < 0) die("socket");
  memset(&sa, 0, sizeof sa);
  sa.sin_family = AF_INET;
  sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  sa.sin_port = htons((unsigned short)port);
  if (nonblock && fcntl(fd, F_SETFL, O_NONBLOCK) < 0) die("O_NONBLOCK");
  if (connect(fd, (struct sockaddr *)&sa, sizeof sa) < 0 && !(nonblock && errno == EINPROGRESS))
    die("connect");
  return fd;
}

static void hold(void) {
  printf("ready\n");
  fflush(stdout);
  alarm(60);
  for (;;) pause();
}

static void small_buffers(int fd) {
  int sz = 65536;
  if (setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &sz, sizeof sz) < 0) die("SO_SNDBUF");
  if (setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &sz, sizeof sz) < 0) die("SO_RCVBUF");
}

int main(int argc, char **argv) {
  const char *mode = argc > 1 ? argv[1] : "";
  int lfd, cfd, sfd, port;

  if (strcmp(mode, "listen") == 0 && argc == 3) {
    lfd = make_listener(atoi(argv[2]));
    printf("listen_port=%d\n", port_of(lfd, 0));
    hold();
  }

  if (strcmp(mode, "backlog") == 0 && argc == 4) {
    int n = atoi(argv[3]);
    int i;
    lfd = make_listener(atoi(argv[2]));
    port = port_of(lfd, 0);
    printf("listen_port=%d\n", port);
    for (i = 1; i <= n; i++) {
      struct pollfd p;
      int err = 0;
      socklen_t elen = sizeof err;
      int done;
      cfd = dial(port, 1);
      p.fd = cfd;
      p.events = POLLOUT;
      p.revents = 0;
      done = poll(&p, 1, 500) == 1 && getsockopt(cfd, SOL_SOCKET, SO_ERROR, &err, &elen) == 0 && err == 0;
      printf("client%d_port=%d\n", i, port_of(cfd, 0));
      printf("client%d_connected=%d\n", i, done);
    }
    hold();
  }

  if (strcmp(mode, "pair") == 0 || strcmp(mode, "closewait") == 0 || strcmp(mode, "timewait") == 0 ||
      strcmp(mode, "queue") == 0 || strcmp(mode, "stall") == 0) {
    lfd = make_listener(8);
    port = port_of(lfd, 0);
    if (strcmp(mode, "stall") == 0) small_buffers(lfd);
    cfd = dial(port, 0);
    if (strcmp(mode, "stall") == 0) small_buffers(cfd);
    sfd = accept(lfd, NULL, NULL);
    if (sfd < 0) die("accept");
    printf("listen_port=%d\n", port);
    printf("client_port=%d\n", port_of(cfd, 0));

    if (strcmp(mode, "closewait") == 0) {
      if (close(cfd) < 0) die("close client");
    } else if (strcmp(mode, "timewait") == 0) {
      char c;
      if (close(cfd) < 0) die("close client");
      if (read(sfd, &c, 1) != 0) die("expected EOF on the server end");
      if (close(sfd) < 0) die("close server");
      if (close(lfd) < 0) die("close listener");
      printf("ready\n");
      return 0;
    } else if (strcmp(mode, "queue") == 0 && argc == 3) {
      int want = atoi(argv[2]);
      char *buf = malloc((size_t)want);
      ssize_t w;
      if (buf == NULL) die("malloc");
      memset(buf, 'x', (size_t)want);
      w = write(cfd, buf, (size_t)want);
      if (w != want) die("short write");
      printf("sent=%d\n", want);
    } else if (strcmp(mode, "stall") == 0) {
      char buf[4096];
      long total = 0;
      int tries;
      memset(buf, 'x', sizeof buf);
      if (fcntl(cfd, F_SETFL, O_NONBLOCK) < 0) die("O_NONBLOCK");
      for (tries = 0; tries < 100000; tries++) {
        ssize_t w = write(cfd, buf, sizeof buf);
        if (w < 0) {
          if (errno == EAGAIN || errno == EWOULDBLOCK) break;
          die("write");
        }
        total += w;
      }
      printf("sent=%ld\n", total);
    }
    hold();
  }

  fprintf(stderr, "usage: sockstate listen B | pair | closewait | timewait | queue N | stall | backlog B N\n");
  return 2;
}
