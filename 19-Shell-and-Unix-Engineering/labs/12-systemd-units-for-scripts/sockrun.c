/*
 * sockrun.c: run a command the way systemd runs a service with the default settings:
 * standard input is /dev/null, and standard output and standard error are the same AF_UNIX
 * stream socket (what StandardOutput=journal gives a service), and SIGPIPE is ignored
 * (IgnoreSIGPIPE=yes, the default in systemd.exec(5)). Everything the command writes
 * is copied to our standard output; the exit status is the command's, or 128 plus the signal.
 * The copy gives up after 20 seconds and kills the command, so a test cannot hang.
 *
 * usage: sockrun COMMAND [ARG...]
 */
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

int main(int argc, char **argv) {
  if (argc < 2) {
    fprintf(stderr, "usage: sockrun COMMAND [ARG...]\n");
    return 2;
  }
  int sv[2];
  if (socketpair(AF_UNIX, SOCK_STREAM, 0, sv) < 0) {
    perror("socketpair");
    return 2;
  }
  pid_t pid = fork();
  if (pid < 0) {
    perror("fork");
    return 2;
  }
  if (pid == 0) {
    close(sv[0]);
    int null = open("/dev/null", O_RDONLY);
    if (null < 0 || dup2(null, 0) < 0 || dup2(sv[1], 1) < 0 || dup2(sv[1], 2) < 0) {
      _exit(126);
    }
    signal(SIGPIPE, SIG_IGN);
    if (null > 2) {
      close(null);
    }
    if (sv[1] > 2) {
      close(sv[1]);
    }
    execvp(argv[1], argv + 1);
    _exit(127);
  }
  close(sv[1]);
  char buf[4096];
  for (;;) {
    struct pollfd p = {sv[0], POLLIN, 0};
    int ready = poll(&p, 1, 20000);
    if (ready < 0 && errno == EINTR) {
      continue;
    }
    if (ready <= 0) {
      kill(pid, SIGKILL);
      break;
    }
    ssize_t n = read(sv[0], buf, sizeof buf);
    if (n <= 0) {
      break;
    }
    for (ssize_t off = 0; off < n;) {
      ssize_t w = write(1, buf + off, (size_t)(n - off));
      if (w < 0) {
        return 2;
      }
      off += w;
    }
  }
  int status;
  while (waitpid(pid, &status, 0) < 0) {
    if (errno != EINTR) {
      return 2;
    }
  }
  if (WIFEXITED(status)) {
    return WEXITSTATUS(status);
  }
  return 128 + WTERMSIG(status);
}
