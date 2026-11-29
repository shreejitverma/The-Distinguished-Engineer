/*
 * sigprobe.c - print the signal state a program inherits, one "key=value" per line.
 *
 * blocked=N       number of blocked signals among 1..31
 * ignored=LIST    names of signals among USR1, TTIN, TTOU, PIPE whose action is SIG_IGN
 * pgid_is_pid=1   when the process is the leader of its process group
 * sid_is_pid=1    when the process is a session leader
 */
#include <signal.h>
#include <stdio.h>
#include <unistd.h>

int main(void) {
  sigset_t cur;
  int i, blocked = 0;
  const struct {
    const char *name;
    int number;
  } watch[] = {{"USR1", SIGUSR1}, {"TTIN", SIGTTIN}, {"TTOU", SIGTTOU}, {"PIPE", SIGPIPE}};
  const char *sep = "";

  if (sigprocmask(SIG_BLOCK, NULL, &cur) != 0) {
    return 2;
  }
  for (i = 1; i <= 31; i++) {
    if (sigismember(&cur, i) == 1) {
      blocked++;
    }
  }
  printf("blocked=%d\n", blocked);
  printf("ignored=");
  for (i = 0; i < 4; i++) {
    struct sigaction sa;
    if (sigaction(watch[i].number, NULL, &sa) == 0 && sa.sa_handler == SIG_IGN) {
      printf("%s%s", sep, watch[i].name);
      sep = ",";
    }
  }
  printf("\n");
  printf("pgid_is_pid=%d\n", getpgrp() == getpid());
  printf("sid_is_pid=%d\n", getsid(0) == getpid());
  return 0;
}
