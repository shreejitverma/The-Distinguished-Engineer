/*
 * sigprobe.c - the "application" the entrypoint wrappers launch in the PID 1 lab.
 *
 * Usage:
 *   sigprobe serve LOG [LINGER_SECS]
 *       Log "READY pid=P ppid=PP", then wait for signals.
 *       TERM: log "GOT TERM", sleep LINGER_SECS (graceful shutdown), log "CLEANUP-DONE", exit 42.
 *       HUP:  log "GOT HUP", exit 43.   USR1: log "GOT USR1" and keep running.
 *       Gives up after 30 s (logs "TIMEOUT", exit 99) so a failed test cannot leave it running.
 *   sigprobe nap LOG MARK SECS
 *       Log READY, sleep SECS with default signal dispositions, create the file MARK, exit 0.
 */
#define _POSIX_C_SOURCE 200809L

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

static volatile sig_atomic_t g_signal = 0;

static void on_signal(int sig) {
  g_signal = sig;
}

static int append(const char *path, const char *text) {
  int fd = open(path, O_WRONLY | O_APPEND | O_CREAT, 0600);
  if (fd < 0) {
    return -1;
  }
  size_t len = strlen(text);
  ssize_t written = write(fd, text, len);
  int rc = (written == (ssize_t)len) ? 0 : -1;
  if (close(fd) < 0) {
    rc = -1;
  }
  return rc;
}

static int log_ready(const char *log) {
  char line[96];
  snprintf(line, sizeof line, "READY pid=%ld ppid=%ld\n", (long)getpid(), (long)getppid());
  return append(log, line);
}

static void sleep_exactly(long seconds) {
  struct timespec req = {seconds, 0};
  while (nanosleep(&req, &req) < 0 && errno == EINTR) {
  }
}

static int serve(const char *log, long linger) {
  struct sigaction sa;
  sigset_t blocked, empty;
  memset(&sa, 0, sizeof sa);
  sa.sa_handler = on_signal;
  sigemptyset(&sa.sa_mask);
  sigemptyset(&blocked);
  sigemptyset(&empty);
  const int sigs[] = {SIGTERM, SIGHUP, SIGUSR1, SIGINT, SIGALRM};
  for (size_t i = 0; i < sizeof sigs / sizeof sigs[0]; i++) {
    if (sigaction(sigs[i], &sa, NULL) < 0) {
      return 1;
    }
    sigaddset(&blocked, sigs[i]);
  }
  /* Block first, then unblock only inside sigsuspend, so no signal can slip between check and wait. */
  if (sigprocmask(SIG_BLOCK, &blocked, NULL) < 0 || log_ready(log) < 0) {
    return 1;
  }
  alarm(30);
  for (;;) {
    while (g_signal == 0) {
      sigsuspend(&empty);
    }
    int sig = g_signal;
    g_signal = 0;
    switch (sig) {
    case SIGTERM:
      if (append(log, "GOT TERM\n") < 0) {
        return 1;
      }
      sleep_exactly(linger);
      if (append(log, "CLEANUP-DONE\n") < 0) {
        return 1;
      }
      return 42;
    case SIGHUP:
      return append(log, "GOT HUP\n") < 0 ? 1 : 43;
    case SIGINT:
      return append(log, "GOT INT\n") < 0 ? 1 : 44;
    case SIGUSR1:
      if (append(log, "GOT USR1\n") < 0) {
        return 1;
      }
      break;
    default:
      return append(log, "TIMEOUT\n") < 0 ? 1 : 99;
    }
  }
}

static int nap(const char *log, const char *mark, long seconds) {
  if (log_ready(log) < 0) {
    return 1;
  }
  sleep_exactly(seconds);
  int fd = open(mark, O_WRONLY | O_CREAT, 0600);
  if (fd < 0 || close(fd) < 0) {
    return 1;
  }
  return 0;
}

int main(int argc, char **argv) {
  if (argc >= 3 && strcmp(argv[1], "serve") == 0) {
    return serve(argv[2], argc >= 4 ? atol(argv[3]) : 0);
  }
  if (argc == 5 && strcmp(argv[1], "nap") == 0) {
    return nap(argv[2], argv[3], atol(argv[4]));
  }
  fprintf(stderr, "usage: sigprobe serve LOG [LINGER] | nap LOG MARK SECS\n");
  return 2;
}
