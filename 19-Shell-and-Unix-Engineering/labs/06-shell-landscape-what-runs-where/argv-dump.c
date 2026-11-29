/* argv-dump.c: print argc and every argument, one per line, to show how a shebang line was split. */
#include <stdio.h>

int main(int argc, char **argv) {
  int i;

  printf("argc=%d\n", argc);
  for (i = 0; i < argc; i++) {
    printf("argv[%d]=%s\n", i, argv[i]);
  }
  return 0;
}
