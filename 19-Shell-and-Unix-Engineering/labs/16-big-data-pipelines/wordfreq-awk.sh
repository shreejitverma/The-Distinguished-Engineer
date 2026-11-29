#!/bin/sh
# wordfreq-awk.sh FILE: the same report as wordfreq-pipe.sh, counted in one awk pass.
# Memory grows with the number of distinct words (one array entry each); only the final ranking sorts.
set -eu

[ "$#" -eq 1 ] || {
  echo "usage: wordfreq-awk.sh FILE" >&2
  exit 2
}

export LC_ALL=C
awk '{ for (i = 1; i <= NF; i++) count[$i]++ } END { for (w in count) print count[w], w }' "$1" \
  | sort -k1,1nr -k2,2
