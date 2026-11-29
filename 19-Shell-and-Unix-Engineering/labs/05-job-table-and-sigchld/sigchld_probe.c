/*
 * Kernel-level SIGCHLD facts the shells are built on.
 * Usage: sigchld_probe coalesce-single|coalesce-loop|ignore|default
 * Prints key=value lines; every mode forks children that exit at once.
 *
 *   coalesce-single  SIGCHLD blocked while 5 children exit; the handler reaps one child per call
 *   coalesce-loop    same, but the handler loops on waitpid(-1, WNOHANG) until it returns 0
 *   ignore           SIGCHLD set to SIG_IGN: the child is auto-reaped and waitpid fails with ECHILD
 *   default          SIGCHLD at SIG_DFL: the exited child stays a zombie until waitpid
 */
#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define NCHILD 5

static volatile sig_atomic_t handler_calls;
static volatile sig_atomic_t reaped_in_handler;
static int loop_in_handler;

static void on_sigchld(int sig)
{
  int saved = errno;
  int status;

  (void)sig;
  handler_calls++;
  if (loop_in_handler) {
    while (waitpid(-1, &status, WNOHANG) > 0) {
      reaped_in_handler++;
    }
  } else if (waitpid(-1, &status, WNOHANG) > 0) {
    reaped_in_handler++;
  }
  errno = saved;
}

/* Give every child at least one second to exit; they only call _exit. */
static void pause_one_second(void)
{
  struct timespec ts = {1, 0};

  while (nanosleep(&ts, &ts) < 0 && errno == EINTR) {
  }
}

static pid_t spawn_exiting_child(int code)
{
  pid_t pid = fork();

  if (pid < 0) {
    perror("fork");
    exit(2);
  }
  if (pid == 0) {
    _exit(code);
  }
  return pid;
}

static const char *errno_name(int e)
{
  switch (e) {
  case ECHILD:
    return "ECHILD";
  case ESRCH:
    return "ESRCH";
  default:
    return "other";
  }
}

static int coalesce(int loop)
{
  struct sigaction sa;
  sigset_t block, old;
  int status;
  int leftover = 0;
  int i;

  loop_in_handler = loop;
  memset(&sa, 0, sizeof sa);
  sa.sa_handler = on_sigchld;
  sigemptyset(&sa.sa_mask);
  if (sigaction(SIGCHLD, &sa, NULL) < 0) {
    perror("sigaction");
    return 2;
  }
  sigemptyset(&block);
  sigaddset(&block, SIGCHLD);
  if (sigprocmask(SIG_BLOCK, &block, &old) < 0) {
    perror("sigprocmask");
    return 2;
  }
  for (i = 0; i < NCHILD; i++) {
    spawn_exiting_child(0);
  }
  pause_one_second();
  /* All five children have exited; SIGCHLD has been generated five times and is pending once. */
  if (sigprocmask(SIG_SETMASK, &old, NULL) < 0) {
    perror("sigprocmask");
    return 2;
  }
  while (waitpid(-1, &status, WNOHANG) > 0) {
    leftover++;
  }
  printf("children=%d\n", NCHILD);
  printf("handler_calls=%d\n", (int)handler_calls);
  printf("reaped_in_handler=%d\n", (int)reaped_in_handler);
  printf("zombies_left_for_main=%d\n", leftover);
  return 0;
}

static int disposition(int ignore)
{
  struct sigaction sa;
  pid_t pid;
  pid_t r;
  int status = 0;
  int e;

  memset(&sa, 0, sizeof sa);
  sa.sa_handler = ignore ? SIG_IGN : SIG_DFL;
  sigemptyset(&sa.sa_mask);
  if (sigaction(SIGCHLD, &sa, NULL) < 0) {
    perror("sigaction");
    return 2;
  }
  pid = spawn_exiting_child(3);
  pause_one_second();
  /* kill(pid, 0) succeeds while the zombie still occupies a process-table slot. */
  e = kill(pid, 0) == 0 ? 0 : errno;
  printf("exited_child_visible=%s\n", e == 0 ? "yes" : errno_name(e));
  r = waitpid(pid, &status, 0);
  if (r < 0) {
    printf("waitpid=-1 errno=%s\n", errno_name(errno));
  } else {
    printf("waitpid=pid exit=%d\n", WIFEXITED(status) ? WEXITSTATUS(status) : -1);
  }
  return 0;
}

int main(int argc, char **argv)
{
  const char *mode = argc > 1 ? argv[1] : "";

  if (strcmp(mode, "coalesce-single") == 0) {
    return coalesce(0);
  }
  if (strcmp(mode, "coalesce-loop") == 0) {
    return coalesce(1);
  }
  if (strcmp(mode, "ignore") == 0) {
    return disposition(1);
  }
  if (strcmp(mode, "default") == 0) {
    return disposition(0);
  }
  fprintf(stderr, "usage: sigchld_probe coalesce-single|coalesce-loop|ignore|default\n");
  return 64;
}
