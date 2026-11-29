#!/bin/sh
# columns: print standard input in N columns, filled down each column first, like ls does.
# This is the paper's "ls | 5" as a separate program, written in awk instead of pr.
# Usage: columns.sh N
# Output cells are separated by one tab; there is no trailing tab and no header.
usage() {
  echo "usage: columns.sh N" >&2
  exit 2
}
[ "$#" -eq 1 ] || usage
case $1 in
  '' | *[!0-9]*) usage ;;
  *) ;;
esac
[ "$1" -ge 1 ] || usage
exec awk -v n="$1" '
  { line[NR] = $0 }
  END {
    rows = int((NR + n - 1) / n)
    for (r = 1; r <= rows; r++) {
      out = ""
      for (c = 0; c < n; c++) {
        i = c * rows + r
        if (i > NR) break
        out = out (c ? "\t" : "") line[i]
      }
      print out
    }
  }'
