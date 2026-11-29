/* bufprobe: show how stdio buffers standard output when it is not a terminal.
 * Usage: bufprobe order  [default|line|none]   three OUT lines on stdout interleaved with three ERR lines on stderr
 *        bufprobe fill   [default|line|none]   20000 times: one "x" on stdout, then one "." written to stderr
 *        bufprobe crash  [default|line|none]   print "before crash" on stdout, then kill ourselves with SIGKILL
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
  fputs("usage: bufprobe order|fill|crash [default|line|none]\n", stderr);
  return 2;
}

int main(int argc, char **argv)
{
  if (argc < 2)
    return usage();
  const char *mode = argv[1];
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
    puts("before crash");
    kill(getpid(), SIGKILL);
    return 1;
  }
  return usage();
}
