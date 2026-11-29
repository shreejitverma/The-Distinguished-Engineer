#!/bin/sh
# late_csv.sh N: write a one-column CSV (header v) with the integers 1..N and then the word oops.
# The sniffer samples 20,480 rows by default, so with N above that the last line is never seen.
set -eu
[ "$#" -eq 1 ] || {
  echo "usage: late_csv.sh N" >&2
  exit 2
}
awk -v n="$1" 'BEGIN { print "v"; for (i = 1; i <= n; i++) print i; print "oops" }'
