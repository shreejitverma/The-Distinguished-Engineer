#!/bin/sh
# Drill 11: a zero-padded number (the month from date +%m) used in arithmetic.
# Usage: d11-leading-zero.sh broken|fixed NUMBER
# Prints NUMBER + 1.
mode=${1-}
m=${2-}

broken() {
  echo $((m + 1))
}

fixed() {
  while [ "${m#0}" != "$m" ]; do
    m=${m#0}
  done
  [ -n "$m" ] || m=0
  echo $((m + 1))
}

case $mode in
  broken) broken ;;
  fixed) fixed ;;
  *)
    echo "usage: $0 broken|fixed NUMBER" >&2
    exit 2
    ;;
esac
