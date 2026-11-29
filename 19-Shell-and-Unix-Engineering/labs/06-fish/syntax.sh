#!/bin/sh
# syntax: run one snippet in this shell and in fish, and print both results on one line.
# Usage: syntax.sh MODE
#   arith backtick for brace status pid func escape errexit: the same POSIX snippet in both shells
#   override: a variable assignment in front of a command, written once for each shell
# Output: sh=[OUTPUT] fish=[RC:OUTPUT] with newlines shown as "/".
# The sh side runs through eval inside a command substitution, which is a subshell, so "set -e" stays contained.
# shellcheck disable=SC2016 # the snippets are code for the shell under test and for fish, not for this script
fish_code=
case $1 in
  arith) code='echo $((1 + 2))' ;;
  backtick) code='echo `echo hi`' ;;
  for) code='for i in 1 2; do echo $i; done' ;;
  brace) code='x=7; echo ${x}' ;;
  status) code='false; echo $?' ;;
  pid) code='echo $$ >/dev/null; echo ok' ;;
  func) code='f() { echo hi; }; f' ;;
  escape) code="printf '%s' a\\nb" ;;
  errexit) code='set -e; false; echo survived' ;;
  override)
    code='foo=banana; foo=gagaga echo $foo'
    fish_code='set foo banana; foo=gagaga echo $foo'
    ;;
  *)
    echo "syntax.sh: unknown mode: $1" >&2
    exit 2
    ;;
esac
: "${fish_code:=$code}"
sh_raw=$(eval "$code" 2>/dev/null)
sh_out=$(printf '%s' "$sh_raw" | tr '\n' '/')
fish_raw=$("${LAB_FISH:-fish}" --no-config -c "$fish_code" 2>/dev/null)
fish_rc=$?
fish_out=$(printf '%s' "$fish_raw" | tr '\n' '/')
printf 'sh=[%s] fish=[%s:%s]\n' "$sh_out" "$fish_rc" "$fish_out"
