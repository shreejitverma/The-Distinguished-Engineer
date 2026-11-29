#!/bin/sh
# Drill 13: a read loop over a file whose last line has no newline.
# Usage: d13-last-line.sh broken|fixed FILE
# Prints "got:LINE" for every line the loop sees.
mode=${1-}
file=${2-}

broken() {
  while read -r line; do
    echo "got:$line"
  done <"$file"
}

fixed() {
  while read -r line || [ -n "$line" ]; do
    echo "got:$line"
  done <"$file"
}

case $mode in
  broken) broken ;;
  fixed) fixed ;;
  *)
    echo "usage: $0 broken|fixed FILE" >&2
    exit 2
    ;;
esac
