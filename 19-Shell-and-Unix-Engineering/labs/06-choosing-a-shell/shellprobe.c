/*
 * shellprobe: small C probes for the questions "which shell runs this?" and "what does it cost?".
 *
 * Build:  "${CC:-cc}" -O1 -Wall -Wextra -Werror -o shellprobe shellprobe.c
 *         "${CC:-cc}" -O1 -Wall -Wextra -Werror -DSHOWARGV -o showargv shellprobe.c
 *
 * showargv (built with -DSHOWARGV) prints its argument vector; use it as a #! interpreter.
 *
 * shellprobe MODE ARGS:
 *   system CMD        run CMD through system(3); print the wait status
 *   popen CMD         run CMD through popen(3); copy its output, print the close status
 *   execve PATH ARG.. execve(2) PATH; if it returns, print the errno name
 *   execvp PATH ARG.. execvp(3) PATH; if it returns, print the errno name
 *   spawn N PROG ARG..  posix_spawnp PROG N times, waiting for each; print the mean wall time
 *   libc              print the C library this probe was built against: glibc, apple, musl, or unknown
 *                     (musl defines no identifying macro, so musl is "Linux without __GLIBC__")
 */
#define _POSIX_C_SOURCE 200809L

#include <errno.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;

#ifdef SHOWARGV
int main(int argc, char **argv)
{
  printf("argc=%d\n", argc);
  for (int i = 1; i < argc; i++)
    printf("argv[%d]=<%s>\n", i, argv[i]);
  return 0;
}
#else
static const char *errno_name(int e)
{
  switch (e) {
  case ENOEXEC: return "ENOEXEC";
  case ENOENT: return "ENOENT";
  case EACCES: return "EACCES";
  case E2BIG: return "E2BIG";
  default: return "OTHER";
  }
}

static int usage(void)
{
  fprintf(stderr, "usage: shellprobe system CMD | popen CMD | execve PATH [ARG..] | execvp PATH [ARG..] | spawn N PROG [ARG..] | libc\n");
  return 2;
}

static double now_us(void)
{
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0)
    return -1.0;
  return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec / 1e3;
}

static const char *libc_name(void)
{
#if defined(__GLIBC__)
  return "glibc";
#elif defined(__APPLE__)
  return "apple";
#elif defined(__linux__)
  return "musl";
#else
  return "unknown";
#endif
}

int main(int argc, char **argv)
{
  if (argc == 2 && strcmp(argv[1], "libc") == 0) {
    printf("%s\n", libc_name());
    return 0;
  }
  if (argc < 3)
    return usage();
  const char *mode = argv[1];

  if (strcmp(mode, "system") == 0) {
    int st = system(argv[2]);
    printf("status=%d\n", st);
    return 0;
  }
  if (strcmp(mode, "popen") == 0) {
    FILE *p = popen(argv[2], "r");
    if (p == NULL) {
      perror("popen");
      return 1;
    }
    char buf[256];
    size_t n;
    while ((n = fread(buf, 1, sizeof buf, p)) > 0) {
      if (fwrite(buf, 1, n, stdout) != n)
        return 1;
    }
    int st = pclose(p);
    printf("status=%d\n", st);
    return 0;
  }
  if (strcmp(mode, "execve") == 0 || strcmp(mode, "execvp") == 0) {
    fflush(stdout);
    if (strcmp(mode, "execve") == 0)
      execve(argv[2], argv + 2, environ);
    else
      execvp(argv[2], argv + 2);
    printf("errno=%s\n", errno_name(errno));
    return 1;
  }
  if (strcmp(mode, "spawn") == 0) {
    if (argc < 4)
      return usage();
    long n = strtol(argv[2], NULL, 10);
    if (n < 1)
      return usage();
    double t0 = now_us();
    for (long i = 0; i < n; i++) {
      pid_t pid;
      int st;
      int rc = posix_spawnp(&pid, argv[3], NULL, NULL, argv + 3, environ);
      if (rc != 0) {
        fprintf(stderr, "posix_spawnp %s: %s\n", argv[3], strerror(rc));
        return 1;
      }
      if (waitpid(pid, &st, 0) != pid || !WIFEXITED(st) || WEXITSTATUS(st) != 0) {
        fprintf(stderr, "child %ld did not exit 0\n", i);
        return 1;
      }
    }
    double t1 = now_us();
    printf("spawns=%ld per_spawn_us=%.0f\n", n, (t1 - t0) / (double)n);
    return 0;
  }
  return usage();
}
#endif
