#!/bin/sh
# run-demo: run demo.elv under elvish with a clean environment and compare stdout with demo.expected.
# Usage: run-demo.sh [ELVISH]   (default: elvish on PATH). Not part of the matrix: no image has elvish.
# Exit status: 0 when stdout and the exit status (2, from the final uncaught exception) match.
here=$(cd "$(dirname "$0")" && pwd) || exit 70
elvish=${1:-elvish}
work=$(mktemp -d "${TMPDIR:-/tmp}/run-demo.XXXXXX") || exit 70
trap 'rm -rf "$work"' EXIT
status=0
env -i PATH="$PATH" HOME="$work" XDG_CONFIG_HOME="$work/cfg" XDG_STATE_HOME="$work/st" \
  NO_COLOR=1 LABIMPORTED=from-env "$elvish" "$here/demo.elv" >"$work/out" 2>"$work/err" || status=$?
cat "$work/out"
printf '[exit=%s]\n' "$status"
printf '%s\n' '--- stderr' && cat "$work/err"
{
  cat "$work/out"
  printf '[exit=%s]\n' "$status"
} | diff - "$here/demo.expected"
