#!/bin/sh
# Drill 6: -e inside a command substitution (the example in POSIX.1-2024 XCU set -e).
# Usage: d06-errexit-substitution.sh plain|chained
# plain: relies on the -e of the parent, chained: lets && carry the failure out of the substitution.
mode=${1-}
set -e

plain() {
  # shellcheck disable=SC2005,SC2046,SC2248,SC2312 # the construct under study, taken from POSIX
  echo $(
    false
    echo one
  ) two
}

chained() {
  v=$(false && echo one) || v=caught
  echo "$v"
}

case $mode in
  plain) plain ;;
  chained) chained ;;
  *)
    echo "usage: $0 plain|chained" >&2
    exit 2
    ;;
esac
