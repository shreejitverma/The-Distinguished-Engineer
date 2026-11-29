#!/bin/sh
# inreplace.sh: fixed-string, audited text replacement, the contract of Homebrew's `inreplace`.
#
# Usage:
#   inreplace.sh gsub FILE BEFORE AFTER   replace every occurrence of the literal BEFORE
#   inreplace.sh sub FILE BEFORE AFTER    replace the first occurrence on the first matching line
#   inreplace.sh sed-naive FILE BEFORE AFTER   the trap: `sed "s/BEFORE/AFTER/g"`, where BEFORE is a regexp
# `gsub` and `sub` print "inreplace failed: expected replacement of BEFORE" and exit 1, leaving FILE
# untouched, when nothing matched (StringInreplaceExtension#gsub! with audit_result: true).
# BEFORE and AFTER travel in the environment, never through awk -v, which processes backslash escapes.
# AWK picks the awk command (default awk); it must be a single word.
# Simplified: works line by line (BEFORE cannot span lines), rewrites FILE in place instead of through an
# atomic rename, and gives a final line without a newline one.
set -u

mode=${1-}
[ "$#" -eq 4 ] || {
  echo "usage: inreplace.sh gsub|sub|sed-naive FILE BEFORE AFTER" >&2
  exit 2
}
file=$2
before=$3
after=$4
[ -f "$file" ] && [ -n "$before" ] || {
  echo "inreplace.sh: FILE must exist and BEFORE must not be empty" >&2
  exit 2
}

case $mode in
  gsub | sub)
    tmp="$file.inreplace.$$"
    # shellcheck disable=SC2016 # the single-quoted text is an awk program, not shell
    IR_BEFORE=$before IR_AFTER=$after "${AWK:-awk}" -v mode="$mode" '
      BEGIN { b = ENVIRON["IR_BEFORE"]; a = ENVIRON["IR_AFTER"]; lb = length(b); n = 0 }
      {
        out = ""
        rest = $0
        while ((i = index(rest, b)) > 0 && (mode == "gsub" || n == 0)) {
          out = out substr(rest, 1, i - 1) a
          rest = substr(rest, i + lb)
          n++
        }
        print out rest
      }
      END { exit (n == 0) ? 3 : 0 }
    ' "$file" >"$tmp"
    rc=$?
    if [ "$rc" -eq 0 ]; then
      cat "$tmp" >"$file"
      rm -f "$tmp"
    else
      rm -f "$tmp"
      echo "inreplace failed: expected replacement of $before" >&2
      exit 1
    fi
    ;;
  sed-naive)
    sed "s/$before/$after/g" "$file"
    ;;
  *)
    echo "inreplace.sh: unknown mode: $mode" >&2
    exit 2
    ;;
esac
