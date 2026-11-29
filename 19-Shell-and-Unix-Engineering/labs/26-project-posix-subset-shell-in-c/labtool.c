/*
 * labtool: process-level probes for the msh lab.
 *   labtool sigdisp           print the SIGINT and SIGQUIT dispositions
 *   labtool fds               print the open descriptors above 2 (or "none")
 *   labtool pid               print this process's pid
 *   labtool reset CMD...      restore default SIGINT/SIGQUIT, unblock all signals, exec CMD
 *   labtool timeout N CMD...  close descriptors above 2, reset signals, run CMD in its own process group,
 *                             and kill the group after N seconds
 */
#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

static volatile sig_atomic_t timed_out;

static void on_alarm(int sig) {
  (void)sig;
  timed_out = 1;
}

static void reset_signals(void) {
  sigset_t all;
  signal(SIGINT, SIG_DFL);
  signal(SIGQUIT, SIG_DFL);
  signal(SIGPIPE, SIG_DFL);
  sigemptyset(&all);
  sigprocmask(SIG_SETMASK, &all, NULL);
}

static const char *disp(int sig) {
  struct sigaction sa;
  if (sigaction(sig, NULL, &sa) < 0) return "error";
  return sa.sa_handler == SIG_IGN ? "ign" : sa.sa_handler == SIG_DFL ? "dfl" : "handler";
}

int main(int argc, char **argv) {
  if (argc < 2) return 2;
  if (!strcmp(argv[1], "sigdisp")) {
    printf("INT=%s QUIT=%s\n", disp(SIGINT), disp(SIGQUIT));
    return 0;
  }
  if (!strcmp(argv[1], "fds")) {
    int any = 0;
    for (int fd = 3; fd < 64; fd++)
      if (fcntl(fd, F_GETFD) >= 0) {
        printf("fd %d\n", fd);
        any = 1;
      }
    if (!any) printf("none\n");
    return 0;
  }
  if (!strcmp(argv[1], "pid")) {
    printf("%ld\n", (long)getpid());
    return 0;
  }
  if (!strcmp(argv[1], "reset") && argc > 2) {
    reset_signals();
    execvp(argv[2], argv + 2);
    perror(argv[2]);
    return 127;
  }
  if (!strcmp(argv[1], "timeout") && argc > 3) {
    int secs = atoi(argv[2]);
    pid_t child = fork();
    if (child < 0) return 2;
    if (child == 0) {
      setpgid(0, 0);
      reset_signals();
      for (int fd = 3; fd < 256; fd++) close(fd); /* the harness leaves descriptors open */
      execvp(argv[3], argv + 3);
      perror(argv[3]);
      _exit(127);
    }
    setpgid(child, child); /* both sides call it, so there is no race */
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = on_alarm; /* no SA_RESTART: waitpid must return EINTR */
    sigaction(SIGALRM, &sa, NULL);
    alarm((unsigned)secs);
    int ws = 0;
    for (;;) {
      pid_t r = waitpid(child, &ws, 0);
      if (r == child) break;
      if (r < 0 && errno == EINTR && timed_out) {
        kill(-child, SIGKILL);
        waitpid(child, &ws, 0);
        fprintf(stderr, "labtool: timed out after %d seconds\n", secs);
        return 124;
      }
      if (r < 0 && errno != EINTR) return 2;
    }
    kill(-child, SIGKILL); /* reap stragglers in the group; harmless if none */
    return WIFEXITED(ws) ? WEXITSTATUS(ws) : 128 + WTERMSIG(ws);
  }
  return 2;
}
