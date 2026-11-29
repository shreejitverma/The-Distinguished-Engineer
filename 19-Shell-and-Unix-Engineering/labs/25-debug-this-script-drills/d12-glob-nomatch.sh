#!/bin/sh
# Drill 12: a for loop over a glob that matches nothing.
# Usage: d12-glob-nomatch.sh broken|fixed DIR
# Prints each *.log file name in DIR between angle brackets.
mode=${1-}
dir=${2-}

broken() {
  for f in "$dir"/*.log; do
    printf '<%s>\n' "${f##*/}"
  done
}

fixed() {
  for f in "$dir"/*.log; do
    [ -e "$f" ] || continue
    printf '<%s>\n' "${f##*/}"
  done
}

case $mode in
  broken) broken ;;
  fixed) fixed ;;
  *)
    echo "usage: $0 broken|fixed DIR" >&2
    exit 2
    ;;
esac
