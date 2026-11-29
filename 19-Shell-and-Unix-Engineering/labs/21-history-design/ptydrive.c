/*
 * ptydrive: run an interactive shell on a pseudo-terminal and type a script into it.
 *
 * Usage: ptydrive QUIET_MS TIMEOUT_S SCRIPT SHELL [ARG...]
 *
 * SHELL is started as the session leader with the pty slave as its controlling terminal.
 * Each line of SCRIPT is typed (followed by a carriage return) once the shell has been
 * silent for QUIET_MS milliseconds, so the previous command has finished and the next
 * prompt is drawn.
 * After the last line the driver waits for the shell to exit on its own (the script must end
 * with `exit` or the equivalent), and kills the process group when TIMEOUT_S seconds pass.
 * Everything the shell prints is copied to standard output.
 * Exit status: the shell's own status, or 124 on timeout, or 125 on a driver error.
 */
#define _XOPEN_SOURCE 600
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static long now_ms(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (long)ts.tv_sec * 1000L + ts.tv_nsec / 1000000L;
}

/* Copy whatever the shell printed to stdout; return the number of bytes copied, -1 on EIO. */
static int drain(int master, int wait_ms) {
  struct pollfd pfd = {.fd = master, .events = POLLIN};
  char buf[4096];
  int total = 0;
  while (poll(&pfd, 1, wait_ms) > 0) {
    ssize_t n = read(master, buf, sizeof buf);
    if (n <= 0) {
      return total > 0 ? total : -1;
    }
    if (write(STDOUT_FILENO, buf, (size_t)n) < 0) {
      return -1;
    }
    total += (int)n;
    wait_ms = 0;
  }
  return total;
}

/* Wait until the shell has printed nothing for quiet_ms; give up at the deadline. */
static int wait_quiet(int master, long quiet_ms, long deadline) {
  long last = now_ms();
  for (;;) {
    int n = drain(master, 50);
    if (n < 0) {
      return -1;
    }
    long t = now_ms();
    if (n > 0) {
      last = t;
    }
    if (t - last >= quiet_ms) {
      return 0;
    }
    if (t >= deadline) {
      return 1;
    }
  }
}

int main(int argc, char **argv) {
  if (argc < 5) {
    fprintf(stderr, "usage: ptydrive QUIET_MS TIMEOUT_S SCRIPT SHELL [ARG...]\n");
    return 125;
  }
  long quiet_ms = atol(argv[1]);
  long deadline = now_ms() + atol(argv[2]) * 1000L;
  FILE *script = fopen(argv[3], "r");
  if (script == NULL) {
    perror("ptydrive: script");
    return 125;
  }
  int master = posix_openpt(O_RDWR | O_NOCTTY);
  if (master < 0 || grantpt(master) < 0 || unlockpt(master) < 0) {
    perror("ptydrive: pty");
    return 125;
  }
  const char *slave_name = ptsname(master);
  if (slave_name == NULL) {
    perror("ptydrive: ptsname");
    return 125;
  }
  signal(SIGPIPE, SIG_IGN);
  pid_t pid = fork();
  if (pid < 0) {
    perror("ptydrive: fork");
    return 125;
  }
  if (pid == 0) {
    close(master);
    if (setsid() < 0) {
      _exit(125);
    }
    int slave = open(slave_name, O_RDWR);
    if (slave < 0) {
      _exit(125);
    }
#ifdef TIOCSCTTY
    if (ioctl(slave, TIOCSCTTY, 0) < 0) {
      _exit(125);
    }
#endif
    dup2(slave, 0);
    dup2(slave, 1);
    dup2(slave, 2);
    if (slave > 2) {
      close(slave);
    }
    fclose(script);
    signal(SIGPIPE, SIG_DFL);
    execvp(argv[4], &argv[4]);
    _exit(127);
  }
  int status = 0;
  int timed_out = 0;
  char line[8192];
  if (wait_quiet(master, quiet_ms, deadline) > 0) {
    timed_out = 1;
  }
  while (!timed_out && fgets(line, sizeof line, script) != NULL) {
    size_t len = strlen(line);
    if (len > 0 && line[len - 1] == '\n') {
      line[len - 1] = '\r';
    }
    if (write(master, line, strlen(line)) < 0) {
      break;
    }
    if (wait_quiet(master, quiet_ms, deadline) > 0) {
      timed_out = 1;
    }
  }
  fclose(script);
  while (!timed_out) {
    pid_t r = waitpid(pid, &status, WNOHANG);
    if (r == pid) {
      drain(master, 0);
      if (WIFEXITED(status)) {
        return WEXITSTATUS(status);
      }
      return 128 + (WIFSIGNALED(status) ? WTERMSIG(status) : 0);
    }
    if (now_ms() >= deadline) {
      timed_out = 1;
      break;
    }
    drain(master, 50);
  }
  kill(-pid, SIGKILL);
  waitpid(pid, &status, 0);
  return 124;
}
