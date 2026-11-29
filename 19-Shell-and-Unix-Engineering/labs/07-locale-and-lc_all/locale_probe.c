/* locale_probe: print what the C library made of the locale environment.
 * It calls setlocale(LC_ALL, "") exactly as a locale-aware utility does at startup,
 * then reports one key=value line per observation.
 * Build: "${CC:-cc}" -o locale_probe locale_probe.c
 */
#include <locale.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include <wctype.h>

static int sign(int v)
{
  return (v > 0) - (v < 0);
}

int main(void)
{
  const char *all = setlocale(LC_ALL, "");
  const char *name;
  wchar_t wc = 0;
  size_t n;
  struct lconv *lc;

  printf("setlocale=%s\n", all ? "ok" : "NULL");
  name = setlocale(LC_CTYPE, NULL);
  printf("ctype=%s\n", name ? name : "NULL");
  name = setlocale(LC_COLLATE, NULL);
  printf("collate=%s\n", name ? name : "NULL");
  name = setlocale(LC_NUMERIC, NULL);
  printf("numeric=%s\n", name ? name : "NULL");
  printf("mb_cur_max=%d\n", (int)MB_CUR_MAX);

  lc = localeconv();
  printf("radix=%s\n", lc->decimal_point);

  printf("strcoll_a_B=%d\n", sign(strcoll("a", "B")));

  /* U+00E9 encoded in UTF-8: the two bytes C3 A9. */
  n = mbrtowc(&wc, "\303\251", 2, NULL);
  if (n == (size_t)-1) {
    printf("mbrtowc_e_acute=EILSEQ\n");
  } else {
    printf("mbrtowc_e_acute=%d\n", (int)n);
  }

  /* Case mapping of ASCII 'i': the Turkish locales map it to U+0130, not 'I'. */
  printf("towupper_i=%#x\n", (unsigned)towupper(L'i'));
  return 0;
}
