/* probe - report whether this process leads its own session and process group. */
#include <stdio.h>
#include <sys/types.h>
#include <unistd.h>

int main(void) {
  pid_t pid = getpid();

  printf("sid_is_pid=%d pgid_is_pid=%d\n", getsid(0) == pid, getpgrp() == pid);
  return 0;
}
