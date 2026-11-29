/* probe.c: report what an external command inherits from the shell that ran it.
 *
 * Prints one line:
 *   argv0=NAME argc=N X=VALUE stdin=KIND sigint=DISP sigquit=DISP
 * KIND is devnull, closed, or other; DISP is ign or dfl; X is - when unset.
 */
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>

static const char *stdin_kind(void)
{
  struct stat in;
  struct stat null;
  FILE *fp;

  if (fstat(0, &in) < 0)
    return "closed";
  fp = fopen("/dev/null", "r");
  if (fp == NULL)
    return "other";
  if (fstat(fileno(fp), &null) < 0) {
    fclose(fp);
    return "other";
  }
  fclose(fp);
  if (S_ISCHR(in.st_mode) && in.st_rdev == null.st_rdev)
    return "devnull";
  return "other";
}

static const char *disposition(int signo)
{
  struct sigaction sa;

  if (sigaction(signo, NULL, &sa) < 0)
    return "error";
  return sa.sa_handler == SIG_IGN ? "ign" : "dfl";
}

int main(int argc, char **argv)
{
  const char *x = getenv("X");

  printf("argv0=%s argc=%d X=%s stdin=%s sigint=%s sigquit=%s\n", argv[0], argc,
         x != NULL ? x : "-", stdin_kind(), disposition(SIGINT),
         disposition(SIGQUIT));
  return 0;
}
