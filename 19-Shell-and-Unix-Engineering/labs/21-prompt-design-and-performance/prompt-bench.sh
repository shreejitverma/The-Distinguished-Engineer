#!/bin/sh
# Compare the two ways a prompt can compute the basename of the current directory.
#   subst:  d=$(BASENAME "$PWD")   one fork and one exec of an external program per iteration
#   expand: d=${PWD##*/}           parameter expansion inside the shell, no process created
# Usage: prompt-bench.sh subst|expand N BASENAME_PATH
# Prints "MODE RESULT" where RESULT is what the last iteration computed.
set -eu

mode=$1
n=$2
external=$3
here=$PWD
i=0
d=

case $mode in
  subst)
    while [ "$i" -lt "$n" ]; do
      d=$("$external" "$here")
      i=$((i + 1))
    done
    ;;
  expand)
    while [ "$i" -lt "$n" ]; do
      d=${here##*/}
      i=$((i + 1))
    done
    ;;
  *)
    printf 'usage: prompt-bench.sh subst|expand N BASENAME_PATH\n' >&2
    exit 2
    ;;
esac
printf '%s %s\n' "$mode" "$d"
