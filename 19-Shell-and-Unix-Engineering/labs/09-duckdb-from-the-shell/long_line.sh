#!/bin/sh
# long_line.sh N: write a CSV with header a and one data line of N letters x.
set -eu
[ "$#" -eq 1 ] || {
  echo "usage: long_line.sh N" >&2
  exit 2
}
awk -v n="$1" 'BEGIN { print "a"; s = "xxxxxxxxxx"; for (i = 0; i < n / 10; i++) printf "%s", s; printf "\n" }'
