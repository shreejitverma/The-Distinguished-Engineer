/* localeprobe: report what the C library made of the locale environment variables.
 * Usage: localeprobe
 * Prints one line: LC_COLLATE=<name> LC_CTYPE=<name> MB_CUR_MAX=<n> strcoll_a_B=<sign> strcmp_a_B=<sign>
 * where the signs are -1, 0 or 1 for the comparison of "a" with "B".
 * In the C locale both signs are 1 (0x61 > 0x42); a collating locale such as en_US.UTF-8 gives
 * strcoll_a_B=-1 because it ranks "a" before "B" while strcmp always compares bytes.
 */
#include <locale.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int sign(int v)
{
  return (v > 0) - (v < 0);
}

int main(void)
{
  if (setlocale(LC_ALL, "") == NULL) {
    fprintf(stderr, "localeprobe: setlocale(LC_ALL, \"\") failed\n");
    return 2;
  }
  const char *coll = setlocale(LC_COLLATE, NULL);
  const char *ctype = setlocale(LC_CTYPE, NULL);
  if (coll == NULL || ctype == NULL) {
    fprintf(stderr, "localeprobe: setlocale query failed\n");
    return 2;
  }
  printf("LC_COLLATE=%s LC_CTYPE=%s MB_CUR_MAX=%d strcoll_a_B=%d strcmp_a_B=%d\n", coll, ctype,
    (int)MB_CUR_MAX, sign(strcoll("a", "B")), sign(strcmp("a", "B")));
  return 0;
}
