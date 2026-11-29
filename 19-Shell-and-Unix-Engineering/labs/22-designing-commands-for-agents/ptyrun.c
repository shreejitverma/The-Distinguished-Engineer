/*
 * ptyrun: run a command with a pseudo-terminal as its controlling terminal, stdin, stdout, and stderr.
 *
 * Usage: ptyrun SECONDS INPUT CMD [ARG...]
 *   INPUT is written to the master side as soon as the child exists ("" writes nothing);
 *   everything the child writes to the terminal is copied to our stdout;
 *   the last line printed is "ptyrun-status: N" (the child's exit status, 128+N for a signal)
 *   or "ptyrun-status: timeout" after SECONDS seconds, when the child's process group is killed.
 * Exit status: 0 when the probe itself worked, 2 on a usage error, 1 on a system call failure.
 * Terminal output arrives with \r\n line endings (the line discipline's ONLCR), and the terminal
 * echoes INPUT back, so a reader should strip \r and expect the echo.
 */
#define _GNU_SOURCE /* glibc declares posix_openpt, grantpt, unlockpt, and ptsname only on request */
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static int fail(const char *what) {
  fprintf(stderr, "ptyrun: %s: %s\n", what, strerror(errno));
  return 1;
}

static long now_ms(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    return 0;
  }
  return (long)ts.tv_sec * 1000L + (long)(ts.tv_nsec / 1000000L);
}

int main(int argc, char **argv) {
  if (argc < 4) {
    fprintf(stderr, "usage: ptyrun SECONDS INPUT CMD [ARG...]\n");
    return 2;
  }
  long limit_ms = atol(argv[1]) * 1000L;
  const char *input = argv[2];

  int master = posix_openpt(O_RDWR | O_NOCTTY);
  if (master < 0) {
    return fail("posix_openpt");
  }
  if (grantpt(master) < 0 || unlockpt(master) < 0) {
    return fail("grantpt/unlockpt");
  }
  const char *slave_name = ptsname(master);
  if (slave_name == NULL) {
    return fail("ptsname");
  }
  int slave = open(slave_name, O_RDWR | O_NOCTTY);
  if (slave < 0) {
    return fail("open slave");
  }

  pid_t pid = fork();
  if (pid < 0) {
    return fail("fork");
  }
  if (pid == 0) {
    close(master);
    if (setsid() < 0) {
      _exit(126);
    }
#ifdef TIOCSCTTY
    if (ioctl(slave, TIOCSCTTY, 0) < 0) {
      _exit(126);
    }
#endif
    if (dup2(slave, 0) < 0 || dup2(slave, 1) < 0 || dup2(slave, 2) < 0) {
      _exit(126);
    }
    if (slave > 2) {
      close(slave);
    }
    execvp(argv[3], argv + 3);
    _exit(127);
  }
  close(slave);

  size_t len = strlen(input);
  if (len > 0 && write(master, input, len) != (ssize_t)len) {
    return fail("write input");
  }

  long deadline = now_ms() + limit_ms;
  int timed_out = 0;
  for (;;) {
    long left = deadline - now_ms();
    if (left <= 0) {
      timed_out = 1;
      break;
    }
    struct pollfd pfd = {.fd = master, .events = POLLIN, .revents = 0};
    int ready = poll(&pfd, 1, (int)left);
    if (ready < 0 && errno == EINTR) {
      continue;
    }
    if (ready < 0) {
      return fail("poll");
    }
    if (ready == 0) {
      continue;
    }
    char buf[4096];
    ssize_t n = read(master, buf, sizeof buf);
    if (n <= 0) {
      break; /* EIO on Linux, 0 on macOS: the last slave descriptor closed */
    }
    if (fwrite(buf, 1, (size_t)n, stdout) != (size_t)n) {
      return fail("fwrite");
    }
  }
  fflush(stdout);

  if (timed_out) {
    if (kill(-pid, SIGKILL) != 0 && kill(pid, SIGKILL) != 0) {
      return fail("kill");
    }
  }
  int status = 0;
  if (waitpid(pid, &status, 0) < 0) {
    return fail("waitpid");
  }
  if (timed_out) {
    printf("ptyrun-status: timeout\n");
  } else if (WIFEXITED(status)) {
    printf("ptyrun-status: %d\n", WEXITSTATUS(status));
  } else {
    printf("ptyrun-status: %d\n", 128 + WTERMSIG(status));
  }
  return 0;
}
