/*
 * timeit: spawn a command RUNS times with posix_spawnp, wait for each, and report wall time.
 * Usage: timeit [-n RUNS] -- CMD [ARG...]
 * Output (stdout): runs=N min_ns=A median_ns=B
 * The child gets stdin, stdout and stderr redirected to /dev/null, so the time is the cost of
 * spawn + run + exit + wait, with no terminal or pipe I/O in it.
 * Exit status: 0 ok, 1 usage, 2 spawn failure, 3 child exited non-zero, 4 child killed by signal.
 */
#include <errno.h>
#include <fcntl.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;

static long long now_ns(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    perror("clock_gettime");
    exit(1);
  }
  return (long long)ts.tv_sec * 1000000000LL + ts.tv_nsec;
}

static int cmp_ll(const void *a, const void *b) {
  long long x = *(const long long *)a;
  long long y = *(const long long *)b;
  return (x > y) - (x < y);
}

int main(int argc, char **argv) {
  int runs = 5;
  int i = 1;
  if (i + 1 < argc && strcmp(argv[i], "-n") == 0) {
    runs = atoi(argv[i + 1]);
    i += 2;
  }
  if (i < argc && strcmp(argv[i], "--") == 0) {
    i++;
  }
  if (runs < 1 || runs > 100000 || i >= argc) {
    fprintf(stderr, "usage: timeit [-n RUNS] -- CMD [ARG...]\n");
    return 1;
  }
  char **cmd = &argv[i];
  long long *t = malloc(sizeof(long long) * (size_t)runs);
  if (t == NULL) {
    perror("malloc");
    return 1;
  }
  posix_spawn_file_actions_t fa;
  posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0);
  posix_spawn_file_actions_addopen(&fa, 1, "/dev/null", O_WRONLY, 0);
  posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0);
  for (int r = 0; r < runs; r++) {
    pid_t pid;
    long long t0 = now_ns();
    int rc = posix_spawnp(&pid, cmd[0], &fa, NULL, cmd, environ);
    if (rc != 0) {
      fprintf(stderr, "timeit: cannot spawn %s: %s\n", cmd[0], strerror(rc));
      return 2;
    }
    int st;
    if (waitpid(pid, &st, 0) != pid) {
      perror("waitpid");
      return 2;
    }
    t[r] = now_ns() - t0;
    if (WIFSIGNALED(st)) {
      fprintf(stderr, "timeit: %s killed by signal %d\n", cmd[0], WTERMSIG(st));
      return 4;
    }
    if (WEXITSTATUS(st) != 0) {
      fprintf(stderr, "timeit: %s exited with status %d\n", cmd[0], WEXITSTATUS(st));
      return 3;
    }
  }
  qsort(t, (size_t)runs, sizeof(long long), cmp_ll);
  printf("runs=%d min_ns=%lld median_ns=%lld\n", runs, t[0], t[runs / 2]);
  free(t);
  return 0;
}
