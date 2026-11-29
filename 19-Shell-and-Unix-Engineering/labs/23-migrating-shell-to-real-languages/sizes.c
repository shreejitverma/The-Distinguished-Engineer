/*
 * sizes.c: the replacement for legacy-sizes.sh.
 *
 * sizes DIR prints "SIZE NAME" for each non-hidden entry of DIR in byte order of the name.
 * Unlike the legacy script it treats a name as one value (no word splitting, no globbing) and
 * it fails with status 1 when DIR cannot be read.
 */
#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

static int by_name(const void *a, const void *b)
{
  return strcmp(*(char *const *)a, *(char *const *)b);
}

int main(int argc, char **argv)
{
  if (argc != 2) {
    fputs("usage: sizes DIR\n", stderr);
    return 2;
  }
  DIR *dir = opendir(argv[1]);
  if (dir == NULL) {
    perror(argv[1]);
    return 1;
  }
  size_t count = 0;
  size_t cap = 16;
  char **names = malloc(cap * sizeof *names);
  struct dirent *ent;
  if (names == NULL) {
    return 1;
  }
  while ((ent = readdir(dir)) != NULL) {
    if (ent->d_name[0] == '.') {
      continue;
    }
    if (count == cap) {
      cap *= 2;
      char **grown = realloc(names, cap * sizeof *names);
      if (grown == NULL) {
        return 1;
      }
      names = grown;
    }
    names[count] = strdup(ent->d_name);
    if (names[count] == NULL) {
      return 1;
    }
    count++;
  }
  closedir(dir);
  qsort(names, count, sizeof *names, by_name);
  for (size_t i = 0; i < count; i++) {
    char path[4096];
    struct stat st;
    snprintf(path, sizeof path, "%s/%s", argv[1], names[i]);
    if (stat(path, &st) < 0) {
      perror(path);
      return 1;
    }
    printf("%lld %s\n", (long long)st.st_size, names[i]);
  }
  return 0;
}
