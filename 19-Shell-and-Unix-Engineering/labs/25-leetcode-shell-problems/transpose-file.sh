#!/bin/sh
# LeetCode 194 Transpose File: rows become columns, fields separated by blanks.
# The table is kept in a two-dimensional array and each output row is written piece by piece,
# so no string is ever grown by repeated concatenation; a short row leaves an empty cell.
# usage: transpose-file.sh FILE
if [ "$#" -ne 1 ]; then
  echo "usage: transpose-file.sh FILE" >&2
  exit 2
fi
awk '
{
  for (c = 1; c <= NF; c++) cell[NR, c] = $c
  if (NF > cols) cols = NF
}
END {
  for (c = 1; c <= cols; c++) {
    for (r = 1; r <= NR; r++) printf "%s%s", (r > 1 ? " " : ""), cell[r, c]
    printf "\n"
  }
}
' <"$1"
