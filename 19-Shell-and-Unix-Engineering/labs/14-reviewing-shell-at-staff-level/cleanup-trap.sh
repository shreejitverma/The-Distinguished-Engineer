#!/bin/sh
# cleanup-trap.sh MODE: create a scratch directory under $TMPDIR, print its path, then end in a
# chosen way, so a test can check whether the cleanup ran.
# MODE: leak (no trap), normal, fail, term (TERM converted to exit), term-keep (the same, with an
# EXIT trap that re-exits with the status it was entered with), kill (SIGKILL, untrappable).
mode=${1:?usage: cleanup-trap.sh MODE}
base=${TMPDIR:-/tmp}
work=$(mktemp -d "$base/work.XXXXXX") || exit 1
printf '%s\n' "$work"
case $mode in
  leak | normal | fail | term | term-keep | kill) ;;
  *)
    rmdir "$work"
    echo "cleanup-trap.sh: unknown mode: $mode" >&2
    exit 64
    ;;
esac
# The EXIT trap runs on exit, on an exit from set -e, and on an exit called from another trap.
# mksh R59 ends with the EXIT trap's own status when exit was called from a signal trap, so
# term-keep saves the status on entry and exits with it.
# shellcheck disable=SC2329 # invoked from the EXIT trap below
keep_exit() {
  rc=$?
  rm -rf "$work"
  exit "$rc"
}
case $mode in
  leak) ;;
  term-keep) trap keep_exit EXIT ;;
  *) trap 'rm -rf "$work"' EXIT ;;
esac
case $mode in
  normal) exit 0 ;;
  fail)
    set -e
    false
    ;;
  term | term-keep)
    trap 'exit 143' TERM
    kill -TERM $$
    ;;
  kill) kill -KILL $$ ;;
  leak) exit 0 ;;
  *) exit 64 ;;
esac
