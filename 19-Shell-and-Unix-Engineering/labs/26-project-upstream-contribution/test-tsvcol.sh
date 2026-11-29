#!/bin/sh
# test-tsvcol.sh TOOL: the regression test that goes with the fix.
# Exit 0 when TOOL keeps empty tab-separated fields, 1 when it does not.
set -u

tool=$1
tab=$(printf '\t')
fail=0

# check INPUT COL EXPECTED
check() {
  # shellcheck disable=SC2086,SC2248 # LAB_SHELL may be a command plus options such as "zsh --emulate sh"
  got=$(printf '%s\n' "$1" | ${LAB_SHELL:-sh} "$tool" "$2") || fail=1
  [ "$got" = "$3" ] || fail=1
}

check "a${tab}${tab}c" 3 c
check "a${tab}${tab}c" 2 ""
check "${tab}b" 2 b
exit "$fail"
