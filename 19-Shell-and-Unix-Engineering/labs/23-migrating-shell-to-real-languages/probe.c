/*
 * probe.c: observe what a shell script cannot see about a process.
 *
 *   probe status CMD [ARG...]  run CMD, then print "exited N" or "signaled N" from the wait status
 *   probe raise SIGNO          reset SIGNO to its default action, unblock it, and raise it
 *   probe argv [ARG...]        print argv[0] and each argument after the mode, with byte lengths
 *   probe epipe                print the inherited SIGPIPE disposition, then write to a pipe
 *                              with no reader and print what that write did
 */
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

static int usage(void)
{
  fputs("usage: probe status CMD [ARG...] | raise SIGNO | argv [ARG...] | epipe\n", stderr);
  return 2;
}

static int do_status(char **argv)
{
  pid_t pid = fork();
  if (pid < 0) {
    perror("fork");
    return 2;
  }
  if (pid == 0) {
    execvp(argv[0], argv);
    perror(argv[0]);
    _exit(127);
  }
  int wstatus;
  pid_t got;
  do {
    got = waitpid(pid, &wstatus, 0);
  } while (got < 0 && errno == EINTR);
  if (got < 0) {
    perror("waitpid");
    return 2;
  }
  if (WIFEXITED(wstatus)) {
    printf("exited %d\n", WEXITSTATUS(wstatus));
  } else if (WIFSIGNALED(wstatus)) {
    printf("signaled %d\n", WTERMSIG(wstatus));
  } else {
    printf("other %d\n", wstatus);
  }
  return 0;
}

static int do_raise(const char *arg)
{
  int signo = atoi(arg);
  sigset_t set;
  if (signo <= 0 || signo >= NSIG) {
    return usage();
  }
  signal(signo, SIG_DFL);
  sigemptyset(&set);
  sigaddset(&set, signo);
  sigprocmask(SIG_UNBLOCK, &set, NULL);
  raise(signo);
  return 99; /* only reached if the signal did not terminate the process */
}

static int do_epipe(void)
{
  struct sigaction sa;
  const char *disposition;
  int fds[2];
  ssize_t n;

  if (sigaction(SIGPIPE, NULL, &sa) < 0) {
    perror("sigaction");
    return 2;
  }
  if (sa.sa_handler == SIG_IGN) {
    disposition = "ignored";
  } else if (sa.sa_handler == SIG_DFL) {
    disposition = "default";
  } else {
    disposition = "handler";
  }
  printf("sigpipe=%s\n", disposition);
  fflush(stdout);
  if (pipe(fds) < 0) {
    perror("pipe");
    return 2;
  }
  close(fds[0]);
  n = write(fds[1], "x", 1);
  if (n < 0) {
    printf("write=%s\n", errno == EPIPE ? "EPIPE" : strerror(errno));
  } else {
    printf("write=%zd\n", n);
  }
  return 0;
}

int main(int argc, char **argv)
{
  if (argc >= 3 && strcmp(argv[1], "status") == 0) {
    return do_status(argv + 2);
  }
  if (argc == 3 && strcmp(argv[1], "raise") == 0) {
    return do_raise(argv[2]);
  }
  if (argc >= 2 && strcmp(argv[1], "argv") == 0) {
    printf("argv[0]=%s\n", argv[0]);
    for (int i = 2; i < argc; i++) {
      printf("%zu:%s\n", strlen(argv[i]), argv[i]);
    }
    return 0;
  }
  if (argc == 2 && strcmp(argv[1], "epipe") == 0) {
    return do_epipe();
  }
  return usage();
}
