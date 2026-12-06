/* bufprobe: show how stdio buffers standard output when it is not a terminal.
 * Usage: bufprobe order  [default|line|none]   three OUT lines on stdout interleaved with three ERR lines on stderr
 *        bufprobe fill   [default|line|none]   20000 times: one "x" on stdout, then one "." written to stderr
 *        bufprobe crash  [default|line|none]   print "started" and "before crash" on stdout, then kill ourselves with SIGKILL
 *        bufprobe libc                         print the C library this probe was built against: glibc, apple, musl, or unknown
 *                                              (musl defines no identifying macro, so musl is "Linux without __GLIBC__")
 * The optional word picks the stdout buffering mode: the stdio default, line buffered, or unbuffered.
 * Run it with both streams on one pipe, for example `bufprobe order 2>&1 | cat`.
 */
#define _XOPEN_SOURCE 700
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define FILL_COUNT 20000

static int usage(void)
{
  fputs("usage: bufprobe order|fill|crash [default|line|none] | bufprobe libc\n", stderr);
  return 2;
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
  if (argc < 2)
    return usage();
  const char *mode = argv[1];
  if (strcmp(mode, "libc") == 0) {
    puts(libc_name());
    return 0;
  }
  const char *buffering = argc > 2 ? argv[2] : "default";
  if (strcmp(buffering, "line") == 0) {
    if (setvbuf(stdout, NULL, _IOLBF, BUFSIZ) != 0)
      return 1;
  } else if (strcmp(buffering, "none") == 0) {
    if (setvbuf(stdout, NULL, _IONBF, 0) != 0)
      return 1;
  } else if (strcmp(buffering, "default") != 0) {
    return usage();
  }

  if (strcmp(mode, "order") == 0) {
    for (int i = 1; i <= 3; i++) {
      printf("OUT %d\n", i);
      fprintf(stderr, "ERR %d\n", i);
    }
    return 0;
  }
  if (strcmp(mode, "fill") == 0) {
    for (int i = 0; i < FILL_COUNT; i++) {
      putchar('x');
      if (write(STDERR_FILENO, ".", 1) != 1)
        return 1;
    }
    return 0;
  }
  if (strcmp(mode, "crash") == 0) {
    /* two lines: musl writes out the first line before its first-write terminal test switches to full buffering */
    puts("started");
    puts("before crash");
    kill(getpid(), SIGKILL);
    return 1;
  }
  return usage();
}
