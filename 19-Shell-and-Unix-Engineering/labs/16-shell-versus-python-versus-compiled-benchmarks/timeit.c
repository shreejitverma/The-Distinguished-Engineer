/*
 * timeit: spawn a command RUNS times with posix_spawnp, wait for each, and report wall time and
 * CPU time.
 * Usage: timeit [-n RUNS] -- CMD [ARG...]
 * Output (stdout): runs=N min_ns=A median_ns=B min_cpu_ns=C median_cpu_ns=D
 * The CPU time of a run is the user plus system time that getrusage(RUSAGE_CHILDREN) gains while
 * it runs: the child and every descendant it waited for. Unlike wall time, it does not grow while
 * the run waits for a CPU that other processes hold.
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
#include <sys/resource.h>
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

static long long children_cpu_ns(void) {
  struct rusage ru;
  if (getrusage(RUSAGE_CHILDREN, &ru) != 0) {
    perror("getrusage");
    exit(1);
  }
  return ((long long)ru.ru_utime.tv_sec + (long long)ru.ru_stime.tv_sec) * 1000000000LL +
         ((long long)ru.ru_utime.tv_usec + (long long)ru.ru_stime.tv_usec) * 1000LL;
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
  long long *c = malloc(sizeof(long long) * (size_t)runs);
  if (t == NULL || c == NULL) {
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
    long long c0 = children_cpu_ns();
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
    c[r] = children_cpu_ns() - c0;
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
  qsort(c, (size_t)runs, sizeof(long long), cmp_ll);
  printf("runs=%d min_ns=%lld median_ns=%lld min_cpu_ns=%lld median_cpu_ns=%lld\n", runs, t[0],
         t[runs / 2], c[0], c[runs / 2]);
  free(t);
  free(c);
  return 0;
}
