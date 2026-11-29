/* gen.c - a miniature of bash's mksyntax.c: a build-time tool that prints a C table, one entry
   per byte value, naming the class flags of each character. It is compiled with CC_FOR_BUILD
   and run on the build machine; the table it prints is compiled for the target. */
#include <stdio.h>
#include <string.h>
#include "flags.h"

static int flags_of(int c)
{
  int f = CWORD;
  if (c != 0 && strchr(shell_meta_chars, c))
    f |= CSHMETA;
  if (c != 0 && strchr(shell_break_chars, c))
    f |= CSHBRK;
  if (c != 0 && strchr(shell_quote_chars, c))
    f |= CQUOTE;
  return f;
}

int main(void)
{
  int i, f, any;
  printf("int sh_syntabsiz = 256;\nint sh_syntaxtab[256] = {\n");
  for (i = 0; i < 256; i++) {
    f = flags_of(i);
    any = 0;
    printf("\t");
    if (f & CSHMETA) { printf("%sCSHMETA", any ? "|" : ""); any = 1; }
    if (f & CSHBRK) { printf("%sCSHBRK", any ? "|" : ""); any = 1; }
    if (f & CQUOTE) { printf("%sCQUOTE", any ? "|" : ""); any = 1; }
    if (!any)
      printf("CWORD");
    printf(",\n");
  }
  printf("};\n");
  return 0;
}
