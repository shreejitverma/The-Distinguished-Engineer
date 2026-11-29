/*
 * wait-status.c: run a command and print how its main process ended, in the terms systemd uses
 * for $EXIT_CODE and $EXIT_STATUS (systemd.exec(5)): "exited N" or "killed NAME".
 * Core dumps are disabled for the child, so a fatal signal always reports "killed".
 *
 * usage: wait-status COMMAND [ARG...]
 */
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <unistd.h>

static const struct {
  int number;
  const char *name;
} signals[] = {
  {SIGHUP, "HUP"},   {SIGINT, "INT"},   {SIGQUIT, "QUIT"}, {SIGILL, "ILL"},   {SIGABRT, "ABRT"},
  {SIGFPE, "FPE"},   {SIGKILL, "KILL"}, {SIGSEGV, "SEGV"}, {SIGPIPE, "PIPE"}, {SIGALRM, "ALRM"},
  {SIGTERM, "TERM"}, {SIGUSR1, "USR1"}, {SIGUSR2, "USR2"},
};

int main(int argc, char **argv) {
  if (argc < 2) {
    fprintf(stderr, "usage: wait-status COMMAND [ARG...]\n");
    return 2;
  }
  pid_t pid = fork();
  if (pid < 0) {
    perror("fork");
    return 2;
  }
  if (pid == 0) {
    struct rlimit no_core = {0, 0};
    if (setrlimit(RLIMIT_CORE, &no_core) < 0) {
      perror("setrlimit");
      _exit(126);
    }
    execvp(argv[1], argv + 1);
    perror(argv[1]);
    _exit(127);
  }
  int status;
  while (waitpid(pid, &status, 0) < 0) {
    if (errno != EINTR) {
      perror("waitpid");
      return 2;
    }
  }
  if (WIFEXITED(status)) {
    printf("exited %d\n", WEXITSTATUS(status));
  } else if (WIFSIGNALED(status)) {
    int sig = WTERMSIG(status);
    const char *name = NULL;
    for (size_t i = 0; i < sizeof signals / sizeof signals[0]; i++) {
      if (signals[i].number == sig) {
        name = signals[i].name;
      }
    }
    if (name != NULL) {
      printf("killed %s\n", name);
    } else {
      printf("killed %d\n", sig);
    }
  }
  return 0;
}
