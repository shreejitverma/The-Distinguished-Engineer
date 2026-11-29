#!/bin/sh
# shell-probe: how the shell running this script sees the two bytes of U+00E9 (e with an
# acute accent) at startup and after each assignment to LC_ALL.
# For each stage it prints the length of the string, ${#s}, and whether the single-character
# pattern ? matches the whole string.
# A shell that sees one character reports len=1 q=match; a byte-oriented shell reports
# len=2 q=nomatch.
# Run it with the starting locale in the environment, for example LC_ALL=C.UTF-8.
s=$(printf '\303\251')
show() {
  case $s in
    ?) q=match ;;
    *) q=nomatch ;;
  esac
  printf '%s len=%s q=%s\n' "$1" "${#s}" "$q"
}
show start
LC_ALL=C
show assigned-C
LC_ALL=C.UTF-8
show assigned-UTF-8
