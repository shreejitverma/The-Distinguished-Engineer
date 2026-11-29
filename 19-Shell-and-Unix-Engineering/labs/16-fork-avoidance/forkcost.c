/*
 * forkcost: time one process creation per iteration, three ways, with MIB mebibytes of touched memory
 * held by the parent.
 *   fork:      fork(), the child checks that it sees a copy of the parent's memory and calls _exit
 *   fork+exec: fork(), the child calls execv(PROG)
 *   spawn:     posix_spawn(PROG)
 * A shell that holds a large array or a big string pays the first column on every command
 * substitution, because it forks with all of that memory mapped; the third column does not copy it.
 * Usage: forkcost MIB ITERS PROG      (PROG is a program that exits 0 at once, for example /bin/true)
 * Output: one line of key=value pairs; bad is the number of children that did not exit 0.
 */
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;

#define PATTERN 0xA5

static double now_us(void)
{
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    perror("clock_gettime");
    exit(2);
  }
  return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec / 1e3;
}

/* reap: wait for pid; return 0 only if it exited with status 0. */
static int reap(pid_t pid)
{
  int st;
  if (waitpid(pid, &st, 0) < 0) {
    return 1;
  }
  return (WIFEXITED(st) && WEXITSTATUS(st) == 0) ? 0 : 1;
}

int main(int argc, char **argv)
{
  if (argc != 4) {
    fprintf(stderr, "usage: forkcost MIB ITERS PROG\n");
    return 2;
  }
  size_t mib = (size_t)strtoul(argv[1], NULL, 10);
  int iters = atoi(argv[2]);
  char *prog = argv[3];
  size_t n = mib << 20;
  if (mib == 0 || iters <= 0) {
    fprintf(stderr, "forkcost: MIB and ITERS must be positive\n");
    return 2;
  }
  unsigned char *buf = malloc(n);
  if (buf == NULL) {
    fprintf(stderr, "forkcost: cannot allocate %zu MiB\n", mib);
    return 2;
  }
  memset(buf, PATTERN, n); /* touch every page so the memory is resident, not just mapped */

  int bad = 0;
  char *args[] = {prog, NULL};

  double t0 = now_us();
  for (int i = 0; i < iters; i++) {
    pid_t pid = fork();
    if (pid < 0) {
      perror("fork");
      return 2;
    }
    if (pid == 0) {
      /* the copy must be intact at both ends, or the child did not get the parent's memory */
      _exit((buf[0] == PATTERN && buf[n - 1] == PATTERN) ? 0 : 3);
    }
    bad += reap(pid);
  }
  double t1 = now_us();

  for (int i = 0; i < iters; i++) {
    pid_t pid = fork();
    if (pid < 0) {
      perror("fork");
      return 2;
    }
    if (pid == 0) {
      execv(prog, args);
      _exit(127);
    }
    bad += reap(pid);
  }
  double t2 = now_us();

  for (int i = 0; i < iters; i++) {
    pid_t pid;
    if (posix_spawn(&pid, prog, NULL, NULL, args, environ) != 0) {
      bad++;
      continue;
    }
    bad += reap(pid);
  }
  double t3 = now_us();

  printf("mib=%zu iters=%d fork_us=%.1f forkexec_us=%.1f spawn_us=%.1f bad=%d\n", mib, iters,
         (t1 - t0) / iters, (t2 - t1) / iters, (t3 - t2) / iters, bad);
  free(buf);
  return bad == 0 ? 0 : 1;
}
