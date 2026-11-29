#!/bin/sh
# chunk-sort.sh INPUT OUTPUT LINES WORKDIR: external merge sort in the shell.
# split cuts INPUT into pieces of LINES lines, one background sort per piece, then sort -m merges them.
# CHUNK_SORT names the per-chunk sort command (default: sort); a failing chunk makes the whole run fail
# and leaves no OUTPUT, so a partial result can never be mistaken for a complete one.
set -eu

[ "$#" -eq 4 ] || {
  echo "usage: chunk-sort.sh INPUT OUTPUT LINES WORKDIR" >&2
  exit 2
}
input=$1
output=$2
lines=$3
work=$(mktemp -d "$4/chunks.XXXXXX")
sorter=${CHUNK_SORT:-sort}

export LC_ALL=C
split -l "$lines" "$input" "$work/c."

nchunks=0
for chunk in "$work"/c.*; do
  nchunks=$((nchunks + 1))
  "$sorter" "$chunk" >"$chunk.sorted" &
  set -- "$@" "$!"
done

# $1..$4 are the original arguments; the background pids follow them.
shift 4
failed=0
for pid in "$@"; do
  wait "$pid" || failed=1
done

if [ "$failed" -ne 0 ]; then
  rm -f "$output"
  rm -rf "$work"
  echo "chunk-sort: a chunk sort failed" >&2
  exit 1
fi

sort -m "$work"/c.*.sorted >"$output"
rm -rf "$work"
echo "chunks=$nchunks"
