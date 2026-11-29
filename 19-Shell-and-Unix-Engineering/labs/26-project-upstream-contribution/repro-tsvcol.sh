#!/bin/sh
# repro-tsvcol.sh VERSION COL FILE: the predicate for ddmin.sh.
# Exit 0 when tsvcol VERSION prints something other than the awk reference for column COL of FILE.
set -u

version=$1
col=$2
file=$3
work=$(mktemp -d) || exit 125
trap 'rm -rf "$work"' 0
# shellcheck disable=SC2086,SC2248 # LAB_SHELL may be a command plus options such as "zsh --emulate sh"
${LAB_SHELL:-sh} "$version" "$col" <"$file" >"$work/got" 2>/dev/null
awk -F '\t' -v c="$col" '{ print $c }' "$file" >"$work/want"
! cmp -s "$work/got" "$work/want"
