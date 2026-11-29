#!/bin/sh
# intersect.sh MODE A B WORKDIR: lines common to files A and B, in byte order.
#   merge   sort both inputs with LC_ALL=C, then comm -12: memory is sort's buffer, spills to disk
#   hash    one awk pass that holds all of A in an array, then streams B: memory grows with A
#   naive   comm -12 on the inputs as given: correct only when both are already sorted
set -eu

[ "$#" -eq 4 ] || {
  echo "usage: intersect.sh merge|hash|naive A B WORKDIR" >&2
  exit 2
}
mode=$1
a=$2
b=$3
export LC_ALL=C

case $mode in
  merge)
    dir=$(mktemp -d "$4/intersect.XXXXXX")
    sort -u "$a" >"$dir/a"
    sort -u "$b" >"$dir/b"
    comm -12 "$dir/a" "$dir/b"
    rm -rf "$dir"
    ;;
  hash)
    awk 'NR == FNR { seen[$0]; next } ($0 in seen) && !done[$0]++' "$a" "$b" | sort
    ;;
  naive)
    comm -12 "$a" "$b" 2>/dev/null || true
    ;;
  *)
    echo "usage: intersect.sh merge|hash|naive A B WORKDIR" >&2
    exit 2
    ;;
esac
