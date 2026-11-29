/*
 * holder.c - hold kernel objects open so lsof has something known to find.
 *
 *   holder fds N         open /dev/null N times (N distinct open file descriptions)
 *   holder unlinked DIR SIZE
 *                        create DIR/gone, write SIZE bytes, unlink it, keep the fd open
 *   holder listen        listen on 127.0.0.1 with an ephemeral TCP port
 *
 * It first closes inherited descriptors 3 to 255, so the descriptor table is known.
 * Every mode prints "PID <pid>" and mode-specific "KEY value" lines, then "READY",
 * and then blocks until killed. alarm(30) bounds the process even if nobody kills it.
 */
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>

static int fail(const char *what) {
  fprintf(stderr, "holder: %s: %s\n", what, strerror(errno));
  return 1;
}

static int open_many(int n) {
  int i;
  for (i = 0; i < n; i++) {
    if (open("/dev/null", O_RDONLY) < 0) {
      return fail("open /dev/null");
    }
  }
  printf("COUNT %d\n", n);
  return 0;
}

static int hold_unlinked(const char *dir, long size) {
  char path[4096];
  char block[4096];
  long left = size;
  int fd;
  if (snprintf(path, sizeof path, "%s/gone", dir) >= (int)sizeof path) {
    fprintf(stderr, "holder: path too long\n");
    return 1;
  }
  fd = open(path, O_RDWR | O_CREAT | O_EXCL, 0600);
  if (fd < 0) {
    return fail("create");
  }
  memset(block, 'x', sizeof block);
  while (left > 0) {
    size_t chunk = left > (long)sizeof block ? sizeof block : (size_t)left;
    ssize_t w = write(fd, block, chunk);
    if (w < 0) {
      return fail("write");
    }
    left -= (long)w;
  }
  if (unlink(path) < 0) {
    return fail("unlink");
  }
  printf("FD %d\n", fd);
  printf("PATH %s\n", path);
  return 0;
}

static int listen_loopback(void) {
  struct sockaddr_in sa;
  socklen_t len = sizeof sa;
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  if (fd < 0) {
    return fail("socket");
  }
  memset(&sa, 0, sizeof sa);
  sa.sin_family = AF_INET;
  sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  if (bind(fd, (struct sockaddr *)&sa, sizeof sa) < 0) {
    return fail("bind");
  }
  if (listen(fd, 5) < 0) {
    return fail("listen");
  }
  if (getsockname(fd, (struct sockaddr *)&sa, &len) < 0) {
    return fail("getsockname");
  }
  printf("FD %d\n", fd);
  printf("PORT %d\n", (int)ntohs(sa.sin_port));
  return 0;
}

int main(int argc, char **argv) {
  int rc = 2;
  int fd;
  /* Close what the caller leaked in (bats, for one, passes descriptors 3 and up) so the
   * descriptor table lsof sees is exactly 0, 1, 2 plus what this program opens. */
  for (fd = 3; fd < 256; fd++) {
    (void)close(fd);
  }
  alarm(30);
  printf("PID %ld\n", (long)getpid());
  if (argc == 3 && strcmp(argv[1], "fds") == 0) {
    rc = open_many(atoi(argv[2]));
  } else if (argc == 4 && strcmp(argv[1], "unlinked") == 0) {
    rc = hold_unlinked(argv[2], atol(argv[3]));
  } else if (argc == 2 && strcmp(argv[1], "listen") == 0) {
    rc = listen_loopback();
  } else {
    fprintf(stderr, "usage: holder fds N | unlinked DIR SIZE | listen\n");
  }
  if (rc != 0) {
    return rc;
  }
  printf("READY\n");
  if (fflush(stdout) != 0) {
    return fail("fflush");
  }
  for (;;) {
    pause();
  }
}
