/*
 * ps_probe.c: helper for the ps-and-process-states lab.
 *
 *   ps_probe title SECS   overwrite argv with RENAMED-TITLE, then sleep SECS seconds
 *   ps_probe vfork SECS   vfork a child that sleeps SECS seconds; the parent waits for it
 *
 * The caller starts it in the background and inspects the pid it got from $!.
 * vfork was removed from POSIX.1-2008, so the vfork mode is a kernel probe, not a recommendation.
 */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static long g_secs;

static void nap(void)
{
  struct timespec ts = {g_secs, 0};

  while (nanosleep(&ts, &ts) < 0 && errno == EINTR) {
    /* resume with the remaining time */
  }
}

/* Overwrite the whole argv block (argv[0] through the end of the last argument) with a new title. */
static void retitle(int argc, char **argv, const char *title)
{
  char *end = argv[argc - 1] + strlen(argv[argc - 1]);
  size_t span = (size_t)(end - argv[0]);

  memset(argv[0], 0, span);
  snprintf(argv[0], span, "%s", title);
}

int main(int argc, char **argv)
{
  pid_t child;

  if (argc != 3) {
    return 2;
  }
  g_secs = strtol(argv[2], NULL, 10);
  if (strcmp(argv[1], "title") == 0) {
    retitle(argc, argv, "RENAMED-TITLE");
    nap();
    return 0;
  }
  if (strcmp(argv[1], "vfork") == 0) {
    child = vfork();
    if (child == 0) {
      nap(); /* the parent stays suspended in the kernel until this child exits */
      _exit(0);
    }
    if (child < 0) {
      return 1;
    }
    return waitpid(child, NULL, 0) == child ? 0 : 1;
  }
  return 2;
}
