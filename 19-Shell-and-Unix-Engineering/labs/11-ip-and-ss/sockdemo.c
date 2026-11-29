/*
 * sockdemo BACKLOG PAYLOAD HOLD
 *
 * Builds a known set of TCP sockets on 127.0.0.1 and holds them open:
 *   - a listener with listen(BACKLOG);
 *   - client C1, accepted by the server as A1; C1 writes PAYLOAD bytes that A1 never reads;
 *   - client C2, connected but never accepted (its server-side socket sits in the accept queue).
 * It prints one line, "port=P closed=Q pid=N ready", where Q is a loopback port that was bound
 * and closed again (so nothing listens on it), then waits until killed or HOLD seconds pass.
 */
#include <arpa/inet.h>
#include <netinet/in.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <unistd.h>

static int die(const char *what) {
  perror(what);
  return 1;
}

static int loopback_socket(void) {
  return socket(AF_INET, SOCK_STREAM, 0);
}

static int bind_loopback(int fd, unsigned short *port) {
  struct sockaddr_in sa = {0};
  socklen_t len = sizeof sa;

  sa.sin_family = AF_INET;
  sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  if (bind(fd, (struct sockaddr *)&sa, sizeof sa) < 0) {
    return -1;
  }
  if (getsockname(fd, (struct sockaddr *)&sa, &len) < 0) {
    return -1;
  }
  *port = ntohs(sa.sin_port);
  return 0;
}

static int dial(unsigned short port) {
  struct sockaddr_in sa = {0};
  int fd = loopback_socket();

  if (fd < 0) {
    return -1;
  }
  sa.sin_family = AF_INET;
  sa.sin_port = htons(port);
  sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  if (connect(fd, (struct sockaddr *)&sa, sizeof sa) < 0) {
    close(fd);
    return -1;
  }
  return fd;
}

int main(int argc, char **argv) {
  unsigned short port = 0;
  unsigned short closed = 0;
  long backlog;
  long payload;
  long hold;
  int fd;
  int c1;
  int c2;
  int a1;
  char buf[4096];
  long left;

  if (argc != 4) {
    fprintf(stderr, "usage: sockdemo BACKLOG PAYLOAD HOLD\n");
    return 2;
  }
  backlog = strtol(argv[1], NULL, 10);
  payload = strtol(argv[2], NULL, 10);
  hold = strtol(argv[3], NULL, 10);
  if (payload < 0 || payload > (long)sizeof buf || hold < 1) {
    fprintf(stderr, "sockdemo: bad arguments\n");
    return 2;
  }

  fd = loopback_socket();
  if (fd < 0 || bind_loopback(fd, &closed) < 0) {
    return die("closed-port socket");
  }
  close(fd);

  fd = loopback_socket();
  if (fd < 0 || bind_loopback(fd, &port) < 0 || listen(fd, (int)backlog) < 0) {
    return die("listener");
  }
  c1 = dial(port);
  if (c1 < 0) {
    return die("connect c1");
  }
  a1 = accept(fd, NULL, NULL);
  if (a1 < 0) {
    return die("accept a1");
  }
  for (left = 0; left < payload; left++) {
    buf[left] = 'x';
  }
  if (payload > 0 && write(c1, buf, (size_t)payload) != payload) {
    return die("write c1");
  }
  c2 = dial(port);
  if (c2 < 0) {
    return die("connect c2");
  }

  alarm((unsigned)hold);
  printf("port=%u closed=%u pid=%ld ready\n", port, closed, (long)getpid());
  fflush(stdout);
  for (;;) {
    pause();
  }
}
