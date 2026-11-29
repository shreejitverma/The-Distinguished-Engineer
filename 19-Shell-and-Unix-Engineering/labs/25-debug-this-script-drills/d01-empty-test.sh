#!/bin/sh
# Drill 1: a test on an unquoted, empty expansion.
# Usage: d01-empty-test.sh broken|fixed VALUE
# Prints "set" or "empty" for VALUE.
mode=${1-}
value=${2-}

broken() {
  # shellcheck disable=SC2070,SC2086,SC2248 # the bug under study: an unquoted operand of -n
  if [ -n $value ]; then echo set; else echo empty; fi
}

fixed() {
  if [ -n "$value" ]; then echo set; else echo empty; fi
}

case $mode in
  broken) broken ;;
  fixed) fixed ;;
  *)
    echo "usage: $0 broken|fixed VALUE" >&2
    exit 2
    ;;
esac
