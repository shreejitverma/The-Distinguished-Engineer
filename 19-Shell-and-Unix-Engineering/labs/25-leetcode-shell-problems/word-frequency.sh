#!/bin/sh
# LeetCode 192 Word Frequency: print "word count" lines, most frequent first.
# Ties are broken by word in byte order, so the output is fully determined.
# usage: word-frequency.sh FILE
if [ "$#" -ne 1 ]; then
  echo "usage: word-frequency.sh FILE" >&2
  exit 2
fi
# A redirection that fails inside a pipeline is lost: sort at the end would still exit 0.
if [ ! -r "$1" ]; then
  echo "cannot read $1" >&2
  exit 2
fi
# The redirection keeps a FILE that starts with "-" from being read as an option.
awk '
{ for (i = 1; i <= NF; i++) count[$i]++ }
END { for (w in count) print w, count[w] }
' <"$1" | LC_ALL=C sort -k2,2nr -k1,1
