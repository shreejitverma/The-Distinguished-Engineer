#!/bin/sh
# truncate-sweep.sh: feed every possible truncation of an installer to a shell through a pipe.
# Usage: truncate-sweep.sh FIXTURE SHELL [SHELL_ARG...]
# For each cut length N from 1 to size-1 it pipes the first N bytes to SHELL and prints
# "N<TAB>TARGET" where TARGET is the path the stand-in remove() received, or "-" if it never ran.
# Cutting at size N means the connection dropped after N bytes.
set -u
fixture=$1
shift
LC_ALL=C
export LC_ALL
# The sentinel preserves trailing newlines in the shell source.
rest=$(cat "$fixture" && printf x) || exit 2
rest=${rest%x}
nl='
'
n=1
prefix=
while [ "${#rest}" -gt 1 ]; do
  tail=${rest#?}
  prefix=$prefix${rest%"$tail"}
  rest=$tail
  out=$(printf '%s' "$prefix" | "$@" 2>/dev/null)
  case $out in
    *"REMOVE "*)
      target=${out#*"REMOVE "}
      target=${target%%"$nl"*}
      ;;
    *)
      target=-
      ;;
  esac
  printf '%s\t%s\n' "$n" "$target"
  n=$((n + 1))
done
