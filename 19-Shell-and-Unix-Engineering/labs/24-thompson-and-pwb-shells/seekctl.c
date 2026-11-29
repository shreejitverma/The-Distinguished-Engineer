/*
 * seekctl: the Thompson-shell control commands, as separate programs that move the offset of fd 0.
 *
 * In the Sixth Edition shell, `exit` and `goto` are not shell syntax.
 * They are external programs (s1/exit.c, s1/goto.c) that act on the command file the shell is reading.
 * That file is the shell's standard input, so its read offset is shared with every child.
 * A child that calls lseek(0, ...) therefore moves the place where the shell reads its next command.
 *
 * Usage:
 *   seekctl exit         seek fd 0 to end of file (s1/exit.c: seek(0, 0, 2))
 *   seekctl goto LABEL   rewind and seek just after the first line ": LABEL" (s1/goto.c)
 *   seekctl tell         print the current offset of fd 0
 *
 * Port notes: ANSI C instead of PDP-11 C; pread() scans the file so the scan itself needs no rewind;
 * the label is read the way goto.c does (skip blanks after the colon, stop at a blank or newline).
 */
#define _POSIX_C_SOURCE 200809L

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int fail(const char *mode)
{
  fprintf(stderr, "seekctl: %s: %s\n", mode, strerror(errno));
  return 1;
}

/* Read all of fd 0 from offset 0 without moving the shared offset. */
static char *slurp(size_t *lenp)
{
  size_t cap = 4096, len = 0;
  char *buf = malloc(cap);
  if (buf == NULL) {
    return NULL;
  }
  for (;;) {
    ssize_t n;
    if (len + 1 >= cap) {
      char *bigger = realloc(buf, cap * 2);
      if (bigger == NULL) {
        free(buf);
        return NULL;
      }
      buf = bigger;
      cap *= 2;
    }
    n = pread(0, buf + len, cap - len - 1, (off_t)len);
    if (n < 0) {
      free(buf);
      return NULL;
    }
    if (n == 0) {
      break;
    }
    len += (size_t)n;
  }
  buf[len] = '\0';
  *lenp = len;
  return buf;
}

static int do_goto(const char *label)
{
  size_t len = 0, want = strlen(label);
  char *buf = slurp(&len);
  const char *p;
  if (buf == NULL) {
    return fail("goto");
  }
  for (p = buf; *p != '\0';) {
    const char *eol = strchr(p, '\n');
    const char *line_end = eol != NULL ? eol : p + strlen(p);
    if (*p == ':') {
      const char *q = p + 1;
      const char *word_end;
      while (q < line_end && *q == ' ') {
        q++;
      }
      word_end = q;
      while (word_end < line_end && *word_end != ' ') {
        word_end++;
      }
      if ((size_t)(word_end - q) == want && strncmp(q, label, want) == 0) {
        off_t target = (off_t)((eol != NULL ? eol + 1 : line_end) - buf);
        free(buf);
        if (lseek(0, target, SEEK_SET) < 0) {
          return fail("goto");
        }
        return 0;
      }
    }
    if (eol == NULL) {
      break;
    }
    p = eol + 1;
  }
  free(buf);
  fputs("seekctl: goto: label not found\n", stderr);
  return 1;
}

int main(int argc, char **argv)
{
  if (argc == 2 && strcmp(argv[1], "exit") == 0) {
    if (lseek(0, 0, SEEK_END) < 0) {
      return fail("exit");
    }
    return 0;
  }
  if (argc == 2 && strcmp(argv[1], "tell") == 0) {
    off_t at = lseek(0, 0, SEEK_CUR);
    if (at < 0) {
      return fail("tell");
    }
    printf("%lld\n", (long long)at);
    return 0;
  }
  if (argc == 3 && strcmp(argv[1], "goto") == 0) {
    return do_goto(argv[2]);
  }
  fputs("usage: seekctl exit | tell | goto LABEL\n", stderr);
  return 2;
}
