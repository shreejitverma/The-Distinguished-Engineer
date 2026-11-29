/*
 * newsession: run a command as the leader of a new session and process group, with a clean
 * signal state, so a test can signal "the group" without ever touching the test runner.
 *
 * Usage: newsession [-i] COMMAND [ARG...]
 *
 * setsid(2), then INT, QUIT, TERM and HUP back to their default dispositions, an empty signal
 * mask, and exec. The new process keeps the caller's pid, so $! in the test is also the
 * process group id. With -i, TERM is ignored instead, the way nohup-style launchers hand a
 * script a signal that was "ignored on entry".
 */
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv)
{
  sigset_t none;
  int ignore_term = 0;
  int first = 1;

  if (argc > 1 && strcmp(argv[1], "-i") == 0) {
    ignore_term = 1;
    first = 2;
  }
  if (first >= argc) {
    fprintf(stderr, "usage: newsession [-i] COMMAND [ARG...]\n");
    return 2;
  }
  if (setsid() < 0) {
    perror("newsession: setsid");
    return 1;
  }
  signal(SIGINT, SIG_DFL);
  signal(SIGQUIT, SIG_DFL);
  signal(SIGHUP, SIG_DFL);
  signal(SIGTERM, ignore_term ? SIG_IGN : SIG_DFL);
  sigemptyset(&none);
  if (sigprocmask(SIG_SETMASK, &none, NULL) != 0) {
    perror("newsession: sigprocmask");
    return 1;
  }
  execvp(argv[first], argv + first);
  perror("newsession: exec");
  return 127;
}
