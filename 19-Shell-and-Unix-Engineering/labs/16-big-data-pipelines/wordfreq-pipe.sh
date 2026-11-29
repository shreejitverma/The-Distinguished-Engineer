#!/bin/sh
# wordfreq-pipe.sh FILE: word frequencies as a sort | uniq -c | sort pipeline.
# Output: "COUNT WORD" lines, highest count first, ties by word in byte order.
# Memory is bounded by sort(1), which spills to temporary files; there is no per-word state in the shell.
set -eu

[ "$#" -eq 1 ] || {
  echo "usage: wordfreq-pipe.sh FILE" >&2
  exit 2
}

export LC_ALL=C
tr -cs 'A-Za-z' '\n' <"$1" \
  | sort \
  | uniq -c \
  | sort -k1,1nr -k2,2 \
  | awk 'NF == 2 { print $1, $2 }'
