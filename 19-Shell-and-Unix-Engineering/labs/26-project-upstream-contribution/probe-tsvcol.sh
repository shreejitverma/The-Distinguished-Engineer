#!/bin/sh
# probe-tsvcol.sh VERSION_FILE: the test command for bisect-run.sh.
# Exit 0: column 3 of "a<TAB><TAB>c" is "c" (good). Exit 1: the bug is present (bad).
# Exit 125: the version cannot be tested (missing, or it fails to run at all).
set -u

[ -r "${1-}" ] || exit 125
tab=$(printf '\t')
# shellcheck disable=SC2086,SC2248 # LAB_SHELL may be a command plus options such as "zsh --emulate sh"
got=$(printf 'a%s%sc\n' "$tab" "$tab" | ${LAB_SHELL:-sh} "$1" 3) || exit 125
[ "$got" = c ]
