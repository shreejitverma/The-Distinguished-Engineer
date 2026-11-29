#!/bin/sh
# parity.sh [-e EXPECTED] OLD NEW CASE...: differential test of two implementations.
# For each CASE (a directory) it runs "OLD CASE" and "NEW CASE" and compares stdout and exit status.
# Output, one line per case:
#   same LABEL                 both implementations agree
#   DIFF LABEL (stdout|status) they disagree and nobody accepted the difference
#   expected-diff LABEL (...)  they disagree and LABEL is listed in the EXPECTED file
#   STALE LABEL                LABEL is listed in EXPECTED but the implementations now agree
# LABEL is the last path component of CASE. Exit status: 0 if every difference is accepted and no
# accepted difference went stale, 1 otherwise, 2 on a usage error.
usage() {
  echo 'usage: parity.sh [-e EXPECTED] OLD NEW CASE...' >&2
  exit 2
}
expected=
while getopts e: opt; do
  case $opt in
    e) expected=$OPTARG ;;
    *) usage ;;
  esac
done
shift $((OPTIND - 1))
[ "$#" -ge 3 ] || usage
old=$1
new=$2
shift 2
work=$(mktemp -d "${TMPDIR:-/tmp}/parity.XXXXXX") || exit 2
trap 'rm -rf "$work"' EXIT
failed=0
for case_dir in "$@"; do
  label=${case_dir##*/}
  "$old" "$case_dir" >"$work/old.out" 2>/dev/null
  old_rc=$?
  "$new" "$case_dir" >"$work/new.out" 2>/dev/null
  new_rc=$?
  what=
  cmp -s "$work/old.out" "$work/new.out" || what=stdout
  [ "$old_rc" -eq "$new_rc" ] || what="${what:+$what, }status $old_rc -> $new_rc"
  listed=0
  if [ -n "$expected" ] && grep -qxF -- "$label" "$expected"; then
    listed=1
  fi
  if [ -z "$what" ] && [ "$listed" -eq 0 ]; then
    echo "same $label"
  elif [ -z "$what" ]; then
    echo "STALE $label"
    failed=1
  elif [ "$listed" -eq 1 ]; then
    echo "expected-diff $label ($what)"
  else
    echo "DIFF $label ($what)"
    failed=1
  fi
done
exit "$failed"
