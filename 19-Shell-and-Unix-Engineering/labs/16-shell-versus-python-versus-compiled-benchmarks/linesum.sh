#!/bin/sh
# linesum.sh: sum the second field of every line of FILE with a shell read loop.
# Usage: linesum.sh FILE
file=${1:?usage: linesum.sh FILE}
sum=0
# shellcheck disable=SC2034 # the first field is read only to be discarded
while read -r first b; do
  sum=$((sum + b))
done <"$file"
printf '%s\n' "$sum"
