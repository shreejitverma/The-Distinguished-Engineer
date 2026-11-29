#!/bin/sh
# ratchet.sh: a per-file, per-code ratchet over `shellcheck -f gcc` output.
#   ratchet.sh snapshot FINDINGS          print the baseline: one `path TAB code TAB count` line per pair, sorted
#   ratchet.sh check BASELINE FINDINGS    exit 1 when any (path, code) pair has more findings than the baseline allows
#   ratchet.sh tighten BASELINE FINDINGS OUT  when check passes, write the new baseline (the current counts) to OUT; else leave OUT alone and exit 1
# The key is (path, code) and never a line number, so edits that only move code do not move the baseline.
# A finding line is `PATH:LINE:COL: severity: message [SCnnnn]`; any other line is ignored.
# Exit 2 means the tool could not run (bad usage, unreadable file, awk failure), never "no findings".
set -eu

# AWK_COUNT defines count_line(), shared by snapshot and check: it counts one gcc line into n[path SUBSEP code].
AWK_COUNT='
function count_line(line,    path, code) {
  if (match(line, /:[0-9][0-9]*:[0-9][0-9]*: /) == 0) return
  path = substr(line, 1, RSTART - 1)
  if (match(line, /\[SC[0-9][0-9]*\]$/) == 0) return
  code = substr(line, RSTART + 1, RLENGTH - 2)
  n[path SUBSEP code]++
}
'

# shellcheck disable=SC2016 # awk program text, not a shell expansion
AWK_SNAPSHOT='
{ count_line($0) }
END { for (k in n) { split(k, p, SUBSEP); printf "%s\t%s\t%d\n", p[1], p[2], n[k] } }
'

# shellcheck disable=SC2016 # awk program text, not a shell expansion
AWK_CHECK='
BEGIN { FS = "\t" }
FILENAME == ARGV[1] { if ($0 != "") base[$1 SUBSEP $2] = $3; next }
{ count_line($0) }
END {
  for (k in n) {
    split(k, p, SUBSEP)
    if (!(k in base)) { printf "new\t%s\t%s\t%d\n", p[1], p[2], n[k]; bad++ }
    else if (n[k] > base[k] + 0) { printf "worse\t%s\t%s\t%d -> %d\n", p[1], p[2], base[k], n[k]; bad++ }
    else if (n[k] < base[k] + 0) { printf "better\t%s\t%s\t%d -> %d\n", p[1], p[2], base[k], n[k]; good++ }
  }
  for (k in base) {
    if (!(k in n)) { split(k, p, SUBSEP); printf "gone\t%s\t%s\t%d -> 0\n", p[1], p[2], base[k]; good++ }
  }
  printf "summary\t%d regressions\t%d improvements\n", bad, good
  if (bad > 0) exit 7
}
'

need_readable() {
  [ -r "$1" ] || {
    printf 'ratchet.sh: cannot read %s\n' "$1" >&2
    exit 2
  }
}

# snapshot FINDINGS: print the sorted counts.
snapshot() {
  need_readable "$1"
  rc=0
  out=$(awk "$AWK_COUNT $AWK_SNAPSHOT" "$1") || rc=$?
  [ "$rc" -eq 0 ] || exit 2
  if [ -n "$out" ]; then
    printf '%s\n' "$out" | LC_ALL=C sort
  fi
}

# check BASELINE FINDINGS: print the differences; return 0 (no regression) or 1.
check() {
  need_readable "$1"
  need_readable "$2"
  rc=0
  out=$(awk "$AWK_COUNT $AWK_CHECK" "$1" "$2") || rc=$?
  case $rc in
    0 | 7) printf '%s\n' "$out" | LC_ALL=C sort ;;
    *) exit 2 ;;
  esac
  [ "$rc" -eq 0 ]
}

[ "$#" -ge 1 ] || {
  printf 'usage: ratchet.sh snapshot FINDINGS | check BASELINE FINDINGS | tighten BASELINE FINDINGS OUT\n' >&2
  exit 2
}
cmd=$1
shift
case $cmd in
  snapshot)
    [ "$#" -eq 1 ] || exit 2
    snapshot "$1"
    ;;
  check)
    [ "$#" -eq 2 ] || exit 2
    check "$1" "$2"
    ;;
  tighten)
    [ "$#" -eq 3 ] || exit 2
    # OUT is written only after the check passed and the snapshot succeeded, so a failed run never leaves a half-written baseline
    # shellcheck disable=SC2310 # a failed check is the expected "regression" outcome and is handled in the else branch
    if check "$1" "$2"; then
      # shellcheck disable=SC2310 # the failure path removes the partial file and exits 2
      snapshot "$2" >"$3.new" || {
        rm -f "$3.new"
        exit 2
      }
      mv "$3.new" "$3"
    else
      exit 1
    fi
    ;;
  *)
    printf 'ratchet.sh: unknown command: %s\n' "$cmd" >&2
    exit 2
    ;;
esac
