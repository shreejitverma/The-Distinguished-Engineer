/*
 * orphanwatch: show what happens to a child when its parent exits.
 *
 * Usage: orphanwatch [-p] DIR
 *
 * Forks a middle process, which forks a watcher and exits as soon as the watcher is ready.
 * With -p the watcher first asks for a parent-death signal, prctl(PR_SET_PDEATHSIG, SIGTERM),
 * where the platform has one (Linux). The watcher then waits up to 3 seconds and writes
 * DIR/watcher.result as "result=R supported=S", where R is
 *   pdeathsig  SIGTERM arrived (the kernel delivered the parent-death signal)
 *   orphaned   the parent pid changed and no signal arrived
 *   attached   the parent never exited (should not happen)
 * and S is yes when this build has PR_SET_PDEATHSIG, otherwise no.
 */
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#ifdef __linux__
#include <sys/prctl.h>
#endif

static volatile sig_atomic_t got_term;

static void on_term(int sig)
{
  (void)sig;
  got_term = 1;
}

static void pause_ms(long ms)
{
  struct timespec ts;

  ts.tv_sec = ms / 1000;
  ts.tv_nsec = (ms % 1000) * 1000000L;
  nanosleep(&ts, NULL);
}

static int write_result(const char *dir, const char *result, int supported)
{
  char line[128];
  char tmp[4096];
  char path[4096];
  int len;
  int fd;

  len = snprintf(line, sizeof line, "result=%s supported=%s\n", result, supported ? "yes" : "no");
  snprintf(tmp, sizeof tmp, "%s/watcher.tmp", dir);
  snprintf(path, sizeof path, "%s/watcher.result", dir);
  fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  if (fd < 0) {
    return 1;
  }
  if (write(fd, line, (size_t)len) != len) {
    close(fd);
    return 1;
  }
  if (close(fd) != 0) {
    return 1;
  }
  return rename(tmp, path) != 0;
}

static int watcher(const char *dir, int use_pdeath, pid_t middle, int ready_fd)
{
  struct sigaction sa;
  int supported = 0;
  int ticks;
  int grace = 0;
  const char *result;

  memset(&sa, 0, sizeof sa);
  sa.sa_handler = on_term;
  sigemptyset(&sa.sa_mask);
  sigaction(SIGTERM, &sa, NULL);
#ifdef PR_SET_PDEATHSIG
  supported = 1;
  if (use_pdeath && prctl(PR_SET_PDEATHSIG, SIGTERM) != 0) {
    return 1;
  }
#else
  (void)use_pdeath;
#endif
  /* The parent may already have died before prctl ran: the documented idiom is to re-check. */
  if (getppid() != middle) {
    return 1;
  }
  if (write(ready_fd, "r", 1) != 1) {
    return 1;
  }
  close(ready_fd);
  for (ticks = 0; ticks < 60 && !got_term; ticks++) {
    pause_ms(50);
    if (getppid() != middle && ++grace > 20) {
      break;
    }
  }
  if (got_term) {
    result = "pdeathsig";
  } else if (getppid() != middle) {
    result = "orphaned";
  } else {
    result = "attached";
  }
  return write_result(dir, result, supported);
}

int main(int argc, char **argv)
{
  const char *dir;
  int use_pdeath = 0;
  int ready[2];
  pid_t middle;
  int status;

  if (argc == 3 && strcmp(argv[1], "-p") == 0) {
    use_pdeath = 1;
    dir = argv[2];
  } else if (argc == 2) {
    dir = argv[1];
  } else {
    fprintf(stderr, "usage: orphanwatch [-p] DIR\n");
    return 2;
  }
  if (pipe(ready) != 0) {
    perror("orphanwatch: pipe");
    return 1;
  }
  middle = fork();
  if (middle < 0) {
    perror("orphanwatch: fork");
    return 1;
  }
  if (middle == 0) {
    pid_t me = getpid();
    pid_t child = fork();
    char c;

    if (child < 0) {
      _exit(1);
    }
    if (child == 0) {
      close(ready[0]);
      _exit(watcher(dir, use_pdeath, me, ready[1]));
    }
    close(ready[1]);
    if (read(ready[0], &c, 1) != 1) {
      _exit(1);
    }
    _exit(0);
  }
  close(ready[0]);
  close(ready[1]);
  if (waitpid(middle, &status, 0) != middle || !WIFEXITED(status)) {
    return 1;
  }
  return WEXITSTATUS(status);
}
