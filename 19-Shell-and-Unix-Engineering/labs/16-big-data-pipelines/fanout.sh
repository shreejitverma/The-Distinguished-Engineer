#!/bin/sh
# fanout.sh WORKDIR: read stdin once, feed two consumers, print what each one counted.
# tee writes a copy to a FIFO that a background wc -c reads while the main pipeline counts lines.
# The FIFO reader is started before tee opens the FIFO, so every open has a peer.
set -eu

[ "$#" -eq 1 ] || {
  echo "usage: fanout.sh WORKDIR < input" >&2
  exit 2
}
dir=$(mktemp -d "$1/fanout.XXXXXX")
mkfifo "$dir/copy"

wc -c <"$dir/copy" >"$dir/bytes" &
reader=$!
tee "$dir/copy" | wc -l >"$dir/lines"
wait "$reader"

lines=$(cat "$dir/lines")
bytes=$(cat "$dir/bytes")
rm -rf "$dir"
echo "lines=$((lines)) bytes=$((bytes))"
