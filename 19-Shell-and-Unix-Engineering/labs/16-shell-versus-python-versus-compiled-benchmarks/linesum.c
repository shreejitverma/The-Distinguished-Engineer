/*
 * linesum: sum the second whitespace-separated integer field of every line of FILE (default: stdin).
 * Usage: linesum [FILE]
 */
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
  char line[4096];
  long long sum = 0;
  FILE *in = stdin;
  if (argc > 1) {
    in = fopen(argv[1], "r");
    if (in == NULL) {
      perror(argv[1]);
      return 1;
    }
  }
  while (fgets(line, sizeof line, in) != NULL) {
    char *p;
    (void)strtol(line, &p, 10);
    sum += strtol(p, NULL, 10);
  }
  printf("%lld\n", sum);
  return 0;
}
