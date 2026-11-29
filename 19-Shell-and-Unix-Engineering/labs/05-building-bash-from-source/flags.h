/* flags.h - character-class flags shared by gen.c and use.c, as bash's syntax.h is shared by
   mksyntax.c and the shell; the strings below are the ones in bash-5.3 syntax.h. */
#define CWORD 0x0000
#define CSHMETA 0x0100
#define CSHBRK 0x0200
#define CQUOTE 0x0800

#define shell_meta_chars "()<>;&|"
#define shell_break_chars "()<>;&| \t\n"
#define shell_quote_chars "\"`'"
