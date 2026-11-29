/*
 * hold: record the facts about this process that signal propagation depends on, then wait.
 *
 * Usage: hold NAME [SECONDS]
 *
 * Writes NAME.info as one line:
 *   pid=P ppid=P pgid=G sid=S INT=d QUIT=d TERM=d HUP=d
 * where d is dfl, ign or handler: the disposition this process inherited across the exec.
 * The file is written to NAME.tmp and renamed, so a reader never sees a partial line.
 * Then it waits SECONDS (default 30) for a signal and exits 0 when the alarm fires.
 */
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static const char *disposition(int sig)
{
  struct sigaction sa;

  if (sigaction(sig, NULL, &sa) != 0) {
    return "err";
  }
  if (sa.sa_handler == SIG_IGN) {
    return "ign";
  }
  if (sa.sa_handler == SIG_DFL) {
    return "dfl";
  }
  return "handler";
}

static void on_alarm(int sig)
{
  (void)sig;
  _exit(0);
}

int main(int argc, char **argv)
{
  char line[512];
  char tmp[4096];
  char path[4096];
  int len;
  int fd;
  unsigned seconds = 30;

  if (argc < 2 || argc > 3) {
    fprintf(stderr, "usage: hold NAME [SECONDS]\n");
    return 2;
  }
  if (argc == 3) {
    seconds = (unsigned)atoi(argv[2]);
  }
  len = snprintf(line, sizeof line, "pid=%ld ppid=%ld pgid=%ld sid=%ld INT=%s QUIT=%s TERM=%s HUP=%s\n",
                 (long)getpid(), (long)getppid(), (long)getpgrp(), (long)getsid(0),
                 disposition(SIGINT), disposition(SIGQUIT), disposition(SIGTERM), disposition(SIGHUP));
  snprintf(tmp, sizeof tmp, "%s.tmp", argv[1]);
  snprintf(path, sizeof path, "%s.info", argv[1]);
  fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  if (fd < 0) {
    perror("hold: open");
    return 1;
  }
  if (write(fd, line, (size_t)len) != len) {
    perror("hold: write");
    return 1;
  }
  if (close(fd) != 0 || rename(tmp, path) != 0) {
    perror("hold: rename");
    return 1;
  }
  signal(SIGALRM, on_alarm);
  alarm(seconds);
  for (;;) {
    pause();
  }
}
