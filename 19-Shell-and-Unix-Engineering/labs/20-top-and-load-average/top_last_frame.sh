#!/bin/sh
# top_last_frame: read the batch output of top on stdin and print only its last frame.
# Frames start at "top - " (procps top), "Processes:" (macOS top) or "Mem: " (BusyBox top).
# Why: the first frame of a batch run has no previous sample for the rates in it, so read the last one.
# Usage: top -b -n 2 -d 1 | top_last_frame.sh [last|count]
#   last    print the last frame (default)
#   count   print how many frames the input held
set -eu

case ${1:-last} in
  last | count) mode=${1:-last} ;;
  *)
    echo "usage: top_last_frame.sh [last|count]" >&2
    exit 2
    ;;
esac

awk -v mode="$mode" '
/^(top - |Processes:|Mem: )/ { n++; buf = "" }
n > 0 { buf = buf $0 "\n" }
END {
  if (mode == "count") print n + 0
  else printf "%s", buf
}'
