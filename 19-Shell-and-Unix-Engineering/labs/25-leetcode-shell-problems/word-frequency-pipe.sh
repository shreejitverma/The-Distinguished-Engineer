#!/bin/sh
# LeetCode 192 again, as the classic pipeline the problem statement asks for.
# tr puts one word per line, sort groups equal words, uniq -c counts each group,
# the second sort orders by count, and awk swaps the columns into "word count".
# usage: word-frequency-pipe.sh FILE
if [ "$#" -ne 1 ]; then
  echo "usage: word-frequency-pipe.sh FILE" >&2
  exit 2
fi
# A redirection that fails inside a pipeline is lost: sort at the end would still exit 0.
if [ ! -r "$1" ]; then
  echo "cannot read $1" >&2
  exit 2
fi
export LC_ALL=C
tr -s '[:space:]' '\n' <"$1" | sed '/^$/d' | sort | uniq -c | sort -k1,1nr -k2,2 | awk '{ print $2, $1 }'
