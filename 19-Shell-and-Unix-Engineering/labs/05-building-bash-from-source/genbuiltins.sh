#!/bin/sh
# genbuiltins: a miniature of bash's builtins/mkbuiltins.c.
# It reads *.def files (directives $BUILTIN, $FUNCTION, $DEPENDS_ON, $SHORT_DOC, $END; every other
# line is documentation) and writes builtext.h (extern declarations) and builtins.c (the table
# static_shell_builtins[], ended by a null entry), as mkbuiltins does (bash-5.3 builtins/mkbuiltins.c).
# Like builtins/Makefile.in, it writes each file to a temporary name and replaces the real one only
# when the content changed, so a make that depends on the file does not rebuild for nothing.
# Usage: genbuiltins.sh DEFDIR OUTDIR [MACRO ...]
# MACRO names are the features compiled in; "$DEPENDS_ON X" keeps an entry only when X is listed,
# "$DEPENDS_ON !X" only when it is not.
# Prints "updated FILE" or "unchanged FILE" for each output file.
# shellcheck disable=SC2016 # the dollar sign in the case patterns is literal: .def directives start with one
defdir=${1:?usage: genbuiltins.sh DEFDIR OUTDIR [MACRO ...]}
out=${2:?usage: genbuiltins.sh DEFDIR OUTDIR [MACRO ...]}
shift 2
defined=" $* "
mkdir -p "$out" || exit 1
ext=$out/builtext.h.new
tab=$out/builtins.c.new
printf '/* builtext.h - the list of builtins found in the defs. */\n' >"$ext"
printf 'struct builtin static_shell_builtins[] = {\n' >"$tab"

# The Posix special built-ins plus "source", the list in mkbuiltins.c special_builtins[].
special=" : . source break continue eval exec exit export readonly return set shift times trap unset "

emit() {
  [ -n "$name" ] || return 0
  [ "$keep" = yes ] || return 0
  printf 'extern int %s (WORD_LIST *);\n' "$func" >>"$ext"
  flags='BUILTIN_ENABLED | STATIC_BUILTIN'
  case $special in
    *" $name "*) flags="$flags | SPECIAL_BUILTIN" ;;
    *) ;;
  esac
  printf '  { "%s", %s, %s, "%s" },\n' "$name" "$func" "$flags" "$short" >>"$tab"
}

for def in "$defdir"/*.def; do
  name='' func='' short='' keep=yes
  while IFS= read -r line; do
    case $line in
      '$BUILTIN '*)
        name=${line#'$BUILTIN '}
        func='' short='' keep=yes
        ;;
      '$FUNCTION '*) func=${line#'$FUNCTION '} ;;
      '$DEPENDS_ON !'*)
        macro=${line#'$DEPENDS_ON !'}
        case $defined in
          *" $macro "*) keep=no ;;
          *) ;;
        esac
        ;;
      '$DEPENDS_ON '*)
        macro=${line#'$DEPENDS_ON '}
        case $defined in
          *" $macro "*) ;;
          *) keep=no ;;
        esac
        ;;
      '$SHORT_DOC '*) short=${line#'$SHORT_DOC '} ;;
      '$END')
        emit
        name='' func='' short='' keep=yes
        ;;
      *) ;;
    esac
  done <"$def"
done
printf '  { (char *)0x0, (sh_builtin_func_t *)0x0, 0, (char *)0x0 }\n};\n' >>"$tab"

# install_if_changed NEW DEST: replace DEST only when the content differs, and say which happened.
install_if_changed() {
  if cmp -s "$1" "$2" 2>/dev/null; then
    rm -f "$1"
    echo "unchanged ${2##*/}"
  else
    mv "$1" "$2"
    echo "updated ${2##*/}"
  fi
}
install_if_changed "$ext" "$out/builtext.h"
install_if_changed "$tab" "$out/builtins.c"
