#!/bin/sh
# probe-find: count how many arguments or lines two ways of listing files produce when one
# file name contains a newline.
# Usage: probe-find.sh DIR   (DIR must exist and be empty; the probe creates files only inside it)
set -eu
cd "$1"
: >plain
odd=$(printf 'a\nb')
: >"$odd"
n=$(find . -type f -exec sh -c 'echo $#' sh {} +)
m=$(find . -type f | {
  c=0
  # shellcheck disable=SC2034 # each line is read only to be counted
  while IFS= read -r junk; do
    c=$((c + 1))
  done
  echo "$c"
})
echo "find -exec: $n arguments"
echo "find | read: $m lines"
