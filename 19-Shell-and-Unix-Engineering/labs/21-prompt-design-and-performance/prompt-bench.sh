#!/bin/sh
# Compare the two ways a prompt can compute the basename of the current directory.
#   subst:  d=$(BASENAME "$PWD")   one fork and one exec of an external program per iteration
#   expand: d=${PWD##*/}           parameter expansion inside the shell, no process created
# Usage: prompt-bench.sh subst|expand N BASENAME_PATH [CLK_PATH]
# Prints "MODE RESULT" (or "MODE RESULT T0_NS T1_NS" when CLK_PATH is given), where RESULT is what
# the last iteration computed and T0_NS..T1_NS bracket only the loop so harness overhead is excluded.
set -eu

mode=$1
n=$2
external=$3
clk=${4-}
here=$PWD
i=0
d=
t0=0

[ -z "$clk" ] || t0=$("$clk")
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
    printf 'usage: prompt-bench.sh subst|expand N BASENAME_PATH [CLK_PATH]\n' >&2
    exit 2
    ;;
esac
if [ -n "$clk" ]; then
  t1=$("$clk")
  printf '%s %s %s %s\n' "$mode" "$d" "$t0" "$t1"
else
  printf '%s %s\n' "$mode" "$d"
fi
