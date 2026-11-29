/* use.c - the "shell" side: includes the generated table and classifies the first byte of each
   argument. Prints "<char> <flags>" per argument. */
#include <stdio.h>
#include "flags.h"
#include "syntax_table.h"

int main(int argc, char **argv)
{
  int i, f;
  for (i = 1; i < argc; i++) {
    f = sh_syntaxtab[(unsigned char)argv[i][0]];
    printf("%c", argv[i][0]);
    if (f == CWORD)
      printf(" CWORD");
    if (f & CSHMETA)
      printf(" CSHMETA");
    if (f & CSHBRK)
      printf(" CSHBRK");
    if (f & CQUOTE)
      printf(" CQUOTE");
    printf("\n");
  }
  return 0;
}
