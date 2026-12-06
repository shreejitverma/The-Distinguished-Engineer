/*
 * cost_harness: native cost probes for the shell cost model lab.
 *
 *   cost_harness nop                      exit 0 (the smallest native program)
 *   cost_harness now                      monotonic microseconds modulo 10^9
 *   cost_harness spawn MODE N BALLAST_MIB time N process creations from a parent
 *                                         that holds BALLAST_MIB MiB of touched memory
 *                                         MODE: fork | forkexec | vforkexec | spawn
 *                                         per_op_us is the mean, min_op_us the fastest one:
 *                                         load only ever adds time, so the fastest of N
 *                                         creations is the cost with the least interference
 *   cost_harness race MODE_A MODE_B N     alternate N creations of each mode and print the
 *                                         fastest of each (min_a_us, min_b_us)
 *   cost_harness pipe CHUNK TOTAL         push TOTAL bytes through a pipe in CHUNK-byte writes
 *
 * Output is one line of key=value pairs.
 */
#include <errno.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#if defined(__clang__) || defined(__GNUC__)
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
#endif

extern char **environ;

static long long now_us(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    perror("clock_gettime");
    exit(2);
  }
  return (long long)ts.tv_sec * 1000000LL + ts.tv_nsec / 1000;
}

static volatile char *ballast;

/* Touch one byte per page so the memory is resident and the page tables are populated. */
static void hold_ballast(long mib) {
  size_t bytes = (size_t)mib * 1024 * 1024;
  long page = sysconf(_SC_PAGESIZE);
  size_t i;
  if (mib <= 0) {
    return;
  }
  ballast = malloc(bytes);
  if (ballast == NULL) {
    fprintf(stderr, "cost_harness: cannot allocate %ld MiB\n", mib);
    exit(2);
  }
  for (i = 0; i < bytes; i += (size_t)page) {
    ballast[i] = 1;
  }
}

static void reap(pid_t pid) {
  int st;
  if (waitpid(pid, &st, 0) < 0 || !WIFEXITED(st) || WEXITSTATUS(st) != 0) {
    fprintf(stderr, "cost_harness: child %ld did not exit 0\n", (long)pid);
    exit(2);
  }
}

/* create: start one child with MODE and return its pid, or -1 (with errno set) on failure, or -2
 * for an unknown mode. A vfork child never returns from here: it execs or calls _exit. */
static pid_t create(const char *self, const char *mode) {
  char *const child_argv[] = {(char *)self, (char *)"nop", NULL};
  pid_t pid;
  if (strcmp(mode, "fork") == 0) {
    pid = fork();
    if (pid == 0) {
      _exit(0);
    }
  } else if (strcmp(mode, "forkexec") == 0) {
    pid = fork();
    if (pid == 0) {
      execv(self, child_argv);
      _exit(127);
    }
  } else if (strcmp(mode, "vforkexec") == 0) {
    pid = vfork();
    if (pid == 0) {
      execv(self, child_argv);
      _exit(127);
    }
  } else if (strcmp(mode, "spawn") == 0) {
    int rc = posix_spawn(&pid, self, NULL, NULL, child_argv, environ);
    if (rc != 0) {
      errno = rc;
      return -1;
    }
  } else {
    return -2;
  }
  return pid;
}

/* timed_create: create and reap one child with MODE; return the microseconds it took, or exit. */
static long long timed_create(const char *self, const char *mode) {
  long long op0 = now_us();
  pid_t pid = create(self, mode);
  if (pid == -2) {
    fprintf(stderr, "cost_harness: unknown spawn mode %s\n", mode);
    exit(2);
  }
  if (pid < 0) {
    perror(mode);
    exit(2);
  }
  reap(pid);
  return now_us() - op0;
}

static int do_spawn(const char *self, const char *mode, long n, long mib) {
  long long t0, t1, op, min_op = -1;
  long i;
  hold_ballast(mib);
  t0 = now_us();
  for (i = 0; i < n; i++) {
    op = timed_create(self, mode);
    if (min_op < 0 || op < min_op) {
      min_op = op;
    }
  }
  t1 = now_us();
  printf("mode=%s n=%ld ballast_mib=%ld total_us=%lld per_op_us=%.1f min_op_us=%lld\n", mode, n,
         mib, t1 - t0, (double)(t1 - t0) / (double)n, min_op);
  return 0;
}

/* do_race: alternate one creation with MODE_A and one with MODE_B, N times, and print the fastest
 * of each. Alternating inside one process makes both modes sample the same moments and the same
 * CPU, so a machine with fast and slow cores cannot hand one mode all the fast samples. */
static int do_race(const char *self, const char *mode_a, const char *mode_b, long n) {
  long long a, b, min_a = -1, min_b = -1;
  long i;
  for (i = 0; i < n; i++) {
    a = timed_create(self, mode_a);
    b = timed_create(self, mode_b);
    if (min_a < 0 || a < min_a) {
      min_a = a;
    }
    if (min_b < 0 || b < min_b) {
      min_b = b;
    }
  }
  printf("race=%s,%s n=%ld min_a_us=%lld min_b_us=%lld\n", mode_a, mode_b, n, min_a, min_b);
  return 0;
}

static int do_pipe(long chunk, long total) {
  int fds[2];
  pid_t pid;
  char *buf;
  long sent = 0, writes = 0;
  long long t0, t1;
  if (chunk <= 0 || total <= 0 || pipe(fds) != 0) {
    fprintf(stderr, "cost_harness: bad pipe arguments\n");
    return 2;
  }
  buf = malloc((size_t)chunk);
  if (buf == NULL) {
    return 2;
  }
  memset(buf, 'x', (size_t)chunk);
  pid = fork();
  if (pid == 0) {
    char rbuf[65536];
    long got = 0;
    ssize_t r;
    close(fds[1]);
    while ((r = read(fds[0], rbuf, sizeof rbuf)) > 0) {
      got += r;
    }
    _exit(got == total ? 0 : 1);
  }
  close(fds[0]);
  t0 = now_us();
  while (sent < total) {
    long want = total - sent < chunk ? total - sent : chunk;
    ssize_t w = write(fds[1], buf, (size_t)want);
    if (w < 0) {
      perror("write");
      return 2;
    }
    sent += (long)w;
    writes++;
  }
  close(fds[1]);
  reap(pid);
  t1 = now_us();
  printf("chunk=%ld total=%ld writes=%ld us=%lld mb_per_s=%.1f\n", chunk, total, writes, t1 - t0,
         (double)total / (double)(t1 - t0));
  return 0;
}

int main(int argc, char **argv) {
  if (argc >= 2 && strcmp(argv[1], "nop") == 0) {
    return 0;
  }
  if (argc >= 2 && strcmp(argv[1], "now") == 0) {
    printf("%lld\n", now_us() % 1000000000LL);
    return 0;
  }
  if (argc == 5 && strcmp(argv[1], "race") == 0) {
    return do_race(argv[0], argv[2], argv[3], atol(argv[4]));
  }
  if (argc == 5 && strcmp(argv[1], "spawn") == 0) {
    return do_spawn(argv[0], argv[2], atol(argv[3]), atol(argv[4]));
  }
  if (argc == 4 && strcmp(argv[1], "pipe") == 0) {
    return do_pipe(atol(argv[2]), atol(argv[3]));
  }
  fprintf(stderr, "usage: cost_harness nop | now | spawn MODE N BALLAST_MIB | race MODE_A MODE_B N | pipe CHUNK TOTAL\n");
  return 2;
}
