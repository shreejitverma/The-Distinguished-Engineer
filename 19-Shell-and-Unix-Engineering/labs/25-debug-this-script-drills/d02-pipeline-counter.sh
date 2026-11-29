#!/bin/sh
# Drill 2: a counter incremented inside the last stage of a pipeline.
# Usage: d02-pipeline-counter.sh broken|fixed
# Prints the number of input lines the loop counted (3 expected).
mode=${1-}

broken() {
  n=0
  # shellcheck disable=SC2030 # the bug under study: n is modified in a pipeline stage
  printf 'a\nb\nc\n' | while read -r _line; do
    n=$((n + 1))
  done
  # shellcheck disable=SC2031 # the bug under study: n was modified in a pipeline stage
  echo "$n"
}

fixed() {
  n=0
  while read -r _line; do
    n=$((n + 1))
  done <<EOT
a
b
c
EOT
  echo "$n"
}

case $mode in
  broken) broken ;;
  fixed) fixed ;;
  *)
    echo "usage: $0 broken|fixed" >&2
    exit 2
    ;;
esac
