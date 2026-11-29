#!/bin/sh
# lcg.sh: the shell implementation of the lcg workload (see lcg.c).
# One iteration is one `[` test, two arithmetic expansions, and two assignments, all in-process.
# Usage: lcg.sh N
n=${1:?usage: lcg.sh N}
x=1
i=0
while [ "$i" -lt "$n" ]; do
  x=$(((x * 75 + 74) % 65537))
  i=$((i + 1))
done
printf '%s\n' "$x"
