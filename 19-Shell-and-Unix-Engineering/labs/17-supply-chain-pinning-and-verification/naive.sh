#!/bin/sh
# naive.sh - the verification mistakes that pin.sh is built to rule out. Lab only; never use these.
#
# Usage: naive.sh MODE PINFILE NAME FILE
#   empty-eq   look the pin up with grep and cut, compare as strings
#   any-line   accept FILE if its digest appears anywhere in the pin file
#   toctou     verify FILE by path, then run FILE by path
set -u

# h FILE: print the SHA-256 of FILE, or nothing at all when FILE cannot be read.
h() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum 2>/dev/null <"$1" | cut -d' ' -f1
  else
    shasum -a 256 2>/dev/null <"$1" | cut -d' ' -f1
  fi
}

[ "$#" -eq 4 ] || {
  echo 'usage: naive.sh MODE PINFILE NAME FILE' >&2
  exit 2
}
mode=$1
pins=$2
name=$3
file=$4

case $mode in
  empty-eq)
    want=$(grep "$name" "$pins" | cut -d' ' -f1)
    got=$(h "$file")
    if [ "$got" = "$want" ]; then
      printf 'OK want=[%s] got=[%s]\n' "$want" "$got"
    else
      echo MISMATCH
      exit 1
    fi
    ;;
  any-line)
    got=$(h "$file")
    if grep -q "$got" "$pins"; then
      echo OK
    else
      echo MISMATCH
      exit 1
    fi
    ;;
  toctou)
    want=$(awk -v n="$name" '$2 == n { print $1 }' "$pins")
    got=$(h "$file")
    if [ "$got" != "$want" ]; then
      echo MISMATCH
      exit 1
    fi
    if [ -n "${PIN_TEST_BETWEEN-}" ]; then
      "$PIN_TEST_BETWEEN" "$file"
    fi
    sh "$file"
    ;;
  *)
    echo "naive.sh: unknown mode $mode" >&2
    exit 2
    ;;
esac
