/*
 * v6glob: a port of the Sixth Edition /etc/glob (usr/source/s1/glob.c) to ANSI C.
 *
 * Usage: v6glob COMMAND [ARG...]
 * Like /etc/glob it expands the ARGs, never COMMAND, and then runs COMMAND with the result.
 *
 * Kept from the original: the matcher (amatch/umatch/match), the way the directory part of a
 * pattern is found, byte-order sorting of each argument's matches, the 522-byte string area,
 * "No match" when no pattern argument matched anything, and the fact that a pattern that
 * matches nothing simply contributes no arguments while another pattern matched.
 *
 * Changed: opendir/readdir instead of reading raw 16-byte directory entries, a bounds-safe
 * buffer (the original check is `s2 > &ab[STRSIZ]`, which lets one extra byte through),
 * unsigned characters instead of 7-bit characters, and execvp instead of /bin and /usr/bin retries.
 */
#define _POSIX_C_SOURCE 200809L

#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define STRSIZ 522 /* size of the generated-characters area in the V6 source */
#define MAXARGS 200

static char ab[STRSIZ + 2]; /* generated characters */
static size_t pos;          /* the original's `string` pointer, as an index */
static char *ava[MAXARGS + 2];
static int nav;
static int ncoll;

static void toolong(void)
{
  fputs("Arg list too long\n", stderr);
  exit(1);
}

static void put(int c)
{
  if (pos > STRSIZ) {
    toolong();
  }
  ab[pos++] = (char)c;
}

/* cat(): copy DIR (plus "/" when SLASH), then NAME and its NUL, into the string area. */
static char *cat(const char *dir, int slash, const char *name)
{
  char *start = &ab[pos];
  const char *s;
  for (s = dir; *s != '\0'; s++) {
    put(*s);
  }
  if (slash) {
    put('/');
  }
  for (s = name; *s != '\0'; s++) {
    put(*s);
  }
  put('\0');
  return start;
}

static int amatch(const char *as, const char *ap);

static int umatch(const char *s, const char *p)
{
  if (*p == '\0') {
    return 1;
  }
  while (*s != '\0') {
    if (amatch(s++, p)) {
      return 1;
    }
  }
  return 0;
}

static int amatch(const char *as, const char *ap)
{
  const char *s = as, *p = ap;
  int scc = (unsigned char)*s;
  int c, cc, ok, lc;
  if (scc != 0) {
    s++;
  }
  switch (c = (unsigned char)*p++) {
  case '[':
    ok = 0;
    lc = 077777;
    while ((cc = (unsigned char)*p++) != 0) {
      if (cc == ']') {
        return ok ? amatch(s, p) : 0;
      } else if (cc == '-') {
        int hi = (unsigned char)*p++;
        if (hi == 0) {
          return 0;
        }
        if (lc <= scc && scc <= hi) {
          ok++;
        }
      } else if (scc == (lc = cc)) {
        ok++;
      }
    }
    return 0;
  case '?':
    return scc != 0 ? amatch(s, p) : 0;
  case '*':
    return umatch(as, p);
  case '\0':
    return scc == 0;
  default:
    if (c != scc) {
      return 0;
    }
    return amatch(s, p);
  }
}

static int match(const char *s, const char *p)
{
  if (*s == '.' && *p != '.') {
    return 0;
  }
  return amatch(s, p);
}

static int cmp(const void *a, const void *b)
{
  return strcmp(*(char *const *)a, *(char *const *)b);
}

static void expand(const char *as)
{
  const char *cs = as;
  char dirbuf[1024];
  const char *dirpath = ".";
  const char *prefix = "";
  const char *pattern;
  int slash = 0;
  DIR *dir;
  struct dirent *ent;
  int first = nav;

  while (*cs != '*' && *cs != '?' && *cs != '[') {
    if (*cs++ == '\0') {
      ava[nav++] = cat(as, 0, "");
      return;
    }
  }
  /* Walk back from the first metacharacter to the slash before it, as glob.c does. */
  for (;;) {
    if (cs == as) {
      pattern = as;
      break;
    }
    if (*--cs == '/') {
      size_t n = (size_t)(cs - as);
      if (n >= sizeof dirbuf) {
        fputs("No directory\n", stderr);
        exit(1);
      }
      memcpy(dirbuf, as, n);
      dirbuf[n] = '\0';
      dirpath = n == 0 ? "/" : dirbuf;
      prefix = dirbuf;
      slash = 1;
      pattern = cs + 1;
      break;
    }
  }
  dir = opendir(dirpath);
  if (dir == NULL) {
    fputs("No directory\n", stderr);
    exit(1);
  }
  while ((ent = readdir(dir)) != NULL) {
    if (match(ent->d_name, pattern)) {
      if (nav >= MAXARGS) {
        toolong();
      }
      ava[nav++] = cat(prefix, slash, ent->d_name);
      ncoll++;
    }
  }
  closedir(dir);
  qsort(&ava[first], (size_t)(nav - first), sizeof ava[0], cmp);
}

int main(int argc, char **argv)
{
  int i;
  if (argc < 3) {
    fputs("Arg count\n", stderr);
    return 1;
  }
  ava[nav++] = argv[1];
  for (i = 2; i < argc; i++) {
    expand(argv[i]);
  }
  if (ncoll == 0) {
    fputs("No match\n", stderr);
    return 1;
  }
  ava[nav] = NULL;
  execvp(ava[0], ava);
  fputs("Command not found.\n", stderr);
  return 1;
}
