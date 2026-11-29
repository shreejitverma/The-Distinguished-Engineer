#!/bin/sh
# Drill 5: read without -r and without IFS= mangles its input.
# Usage: d05-read-backslash.sh broken|fixed FILE
# Reads the first line of FILE and prints it between brackets.
mode=${1-}
file=${2-}

broken() {
  # shellcheck disable=SC2162 # the bug under study: read without -r treats backslash as an escape
  read x <"$file"
  printf '[%s]\n' "$x"
}

fixed() {
  IFS= read -r x <"$file"
  printf '[%s]\n' "$x"
}

case $mode in
  broken) broken ;;
  fixed) fixed ;;
  *)
    echo "usage: $0 broken|fixed FILE" >&2
    exit 2
    ;;
esac
