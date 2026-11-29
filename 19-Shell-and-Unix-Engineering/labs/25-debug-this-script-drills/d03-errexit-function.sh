#!/bin/sh
# Drill 3: set -e is ignored inside a function called from an AND-OR list.
# Usage: d03-errexit-function.sh broken|fixed
# Prints "started" when the function body ran past its failing command, else "failed".
mode=${1-}
set -e

start_broken() {
  false
  echo started
}

start_fixed() {
  false || return 1
  echo started
}

run_broken() {
  # shellcheck disable=SC2310 # the bug under study: set -e is ignored in a function used as a condition
  start_broken || echo failed
}

run_fixed() {
  # shellcheck disable=SC2310 # the guard is the explicit || return 1 inside start_fixed
  start_fixed || echo failed
}

case $mode in
  broken) run_broken ;;
  fixed) run_fixed ;;
  *)
    echo "usage: $0 broken|fixed" >&2
    exit 2
    ;;
esac
