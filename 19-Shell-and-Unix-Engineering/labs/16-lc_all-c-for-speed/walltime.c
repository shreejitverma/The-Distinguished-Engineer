/* walltime: best-of-N wall-clock time of a command, with stdin from a file and stdout discarded.
 * Usage: walltime N INPUT-FILE CMD [ARG...]
 * Prints the best (smallest) elapsed time in seconds with millisecond resolution, e.g. "0.155".
 * Exit status: 0 on success, 2 on a usage or system-call error, 3 if the command failed.
 */
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static double now(void)
{
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    perror("clock_gettime");
    exit(2);
  }
  return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

int main(int argc, char **argv)
{
  if (argc < 4) {
    fprintf(stderr, "usage: walltime N INPUT-FILE CMD [ARG...]\n");
    return 2;
  }
  int runs = atoi(argv[1]);
  if (runs < 1) {
    fprintf(stderr, "walltime: N must be >= 1\n");
    return 2;
  }
  double best = -1.0;
  for (int i = 0; i < runs; i++) {
    double t0 = now();
    pid_t pid = fork();
    if (pid < 0) {
      perror("fork");
      return 2;
    }
    if (pid == 0) {
      int in = open(argv[2], O_RDONLY);
      int out = open("/dev/null", O_WRONLY);
      if (in < 0 || out < 0 || dup2(in, 0) < 0 || dup2(out, 1) < 0) {
        perror("walltime child");
        _exit(127);
      }
      execvp(argv[3], argv + 3);
      perror(argv[3]);
      _exit(127);
    }
    int st = 0;
    if (waitpid(pid, &st, 0) < 0) {
      perror("waitpid");
      return 2;
    }
    double dt = now() - t0;
    if (!WIFEXITED(st) || WEXITSTATUS(st) != 0)
      return 3;
    if (best < 0 || dt < best)
      best = dt;
  }
  printf("%.3f\n", best);
  return 0;
}
