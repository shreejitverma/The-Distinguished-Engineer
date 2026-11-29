/* sieve: McIlroy's coroutine prime sieve as Unix processes joined by pipes.
 * Usage: sieve LIMIT
 * A source process writes 2..LIMIT into a pipe; each prime the sink receives
 * spawns one more cull process that removes that prime's multiples, so the
 * pipeline grows by one process and one pipe per prime.
 * Prints the primes on stdout and "processes=N" on stderr, where N counts
 * every fork this program performed.
 */
#include <stdio.h>
#include <stdlib.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

/* Read one int; returns 1 on success, 0 on EOF, -1 on error. */
static int get(int fd, int *n) {
  char *p = (char *)n;
  size_t have = 0;
  while (have < sizeof *n) {
    ssize_t r = read(fd, p + have, sizeof *n - have);
    if (r < 0)
      return -1;
    if (r == 0)
      return have == 0 ? 0 : -1;
    have += (size_t)r;
  }
  return 1;
}

static int put(int fd, int n) {
  return write(fd, &n, sizeof n) == (ssize_t)sizeof n ? 0 : -1;
}

static void source(int out, int limit) {
  int n;
  for (n = 2; n <= limit; n++)
    if (put(out, n) < 0)
      _exit(1);
  _exit(0);
}

static void cull(int in, int out, int p) {
  int n, r;
  while ((r = get(in, &n)) > 0)
    if (n % p != 0 && put(out, n) < 0)
      _exit(1);
  _exit(r < 0 ? 1 : 0);
}

int main(int argc, char **argv) {
  int limit, in, n, r, forks = 0, failed = 0;
  int pd[2];
  pid_t pid;
  if (argc != 2 || (limit = atoi(argv[1])) < 2) {
    fprintf(stderr, "usage: sieve LIMIT (LIMIT >= 2)\n");
    return 64;
  }
  if (pipe(pd) < 0) {
    perror("pipe");
    return 1;
  }
  if ((pid = fork()) < 0) {
    perror("fork");
    return 1;
  }
  if (pid == 0) {
    close(pd[0]);
    source(pd[1], limit);
  }
  forks++;
  close(pd[1]);
  in = pd[0];
  while ((r = get(in, &n)) > 0) {
    int next[2];
    printf("%d\n", n);
    fflush(stdout);
    if (pipe(next) < 0) {
      perror("pipe");
      return 1;
    }
    if ((pid = fork()) < 0) {
      perror("fork");
      return 1;
    }
    if (pid == 0) {
      close(next[0]);
      cull(in, next[1], n);
    }
    forks++;
    close(in);
    close(next[1]);
    in = next[0];
  }
  if (r < 0)
    failed = 1;
  close(in);
  while (wait(NULL) > 0)
    ;
  fprintf(stderr, "processes=%d\n", forks);
  return failed;
}
