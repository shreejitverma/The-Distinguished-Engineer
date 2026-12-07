#!/bin/sh
# triage.sh MODE [ARG...]: log-triage pipeline stages that read a log on stdin (or files named as operands).
#
#   top FIELD [N]       top N values (default 10) of whitespace field FIELD as COUNT<TAB>VALUE, by sort | uniq -c
#   top1 FIELD [N]      the same answer from one awk pass with an associative array, then a sort of the summary
#   pctl P FIELD        nearest-rank percentile P (1..100) of the numeric field FIELD; non-numeric rows are skipped
#                       and reported as "skipped=K" on stderr
#   clf-iso             rewrite the Common Log Format timestamp as a sortable "YYYY-MM-DDTHH:MM:SS " prefix
#                       (the zone offset is not normalized); malformed rows are skipped and reported on stderr
#   missing A B         lines of file A that do not occur in file B, as sorted unique lines (sort -u, comm -23)
#   safe                replace every byte except TAB, LF and printable ASCII by "?" so the log is safe to display
#   cat-all FILE...     concatenate plain and gzip-compressed files, deciding by the gzip magic bytes; the exit
#                       status is 1 if any file failed, but the remaining files are still written
#
# Every mode runs in the C locale: byte order for sort and comm, byte semantics for awk and tr.
set -eu

LC_ALL=C
export LC_ALL
tab=$(printf '\t')

usage() {
  printf 'usage: triage.sh top|top1 FIELD [N] | pctl P FIELD | clf-iso | missing A B | safe | cat-all FILE...\n' >&2
  exit 2
}

# require_uint WORD: reject anything other than a non-empty string of decimal digits.
require_uint() {
  case $1 in
    '' | *[!0-9]*) usage ;;
    *) ;;
  esac
}

# rank_by_count: read COUNT<TAB>VALUE rows, write them by count descending, then value ascending.
rank_by_count() {
  sort -t "$tab" -k1,1nr -k2
}

mode=${1-}
[ "$#" -gt 0 ] && shift

case $mode in
  top | top1)
    [ "$#" -ge 1 ] && [ "$#" -le 2 ] || usage
    field=$1
    n=${2:-10}
    require_uint "$field"
    [ "$field" -ge 1 ] || usage
    require_uint "$n"
    if [ "$mode" = top ]; then
      # uniq compares a line only with the line before it, so sort must come first.
      # uniq -c pads the count (width 7 in GNU, 4 in BSD); sed trims the padding and inserts a tab.
      awk -v f="$field" '{ print $f }' \
        | sort \
        | uniq -c \
        | sed "s/^ *\\([0-9][0-9]*\\) /\\1$tab/" \
        | rank_by_count \
        | head -n "$n"
    else
      awk -v f="$field" '{ c[$f]++ } END { for (k in c) printf "%d\t%s\n", c[k], k }' \
        | rank_by_count \
        | head -n "$n"
    fi
    ;;
  pctl)
    [ "$#" -eq 2 ] || usage
    p=$1
    field=$2
    require_uint "$p"
    [ "$p" -ge 1 ] && [ "$p" -le 100 ] || usage
    require_uint "$field"
    [ "$field" -ge 1 ] || usage
    awk -v f="$field" '
      $f ~ /^[0-9]+(\.[0-9]+)?$/ { print $f; next }
      { skipped++ }
      END { if (skipped > 0) printf "skipped=%d\n", skipped > "/dev/stderr" }' \
      | sort -n \
      | awk -v p="$p" '
        { v[NR] = $1 }
        END {
          if (NR == 0) exit 3
          # nearest rank: ceil(p * NR / 100) in integer arithmetic, clamped to 1..NR
          r = int((p * NR + 99) / 100)
          if (r < 1) r = 1
          if (r > NR) r = NR
          print v[r]
        }'
    ;;
  clf-iso)
    [ "$#" -eq 0 ] || usage
    awk '
      {
        ts = $4
        sub(/^\[/, "", ts)
        if (ts !~ /^[0-9][0-9]\/[A-Z][a-z][a-z]\/[0-9][0-9][0-9][0-9]:[0-9][0-9]:[0-9][0-9]:[0-9][0-9]$/) { bad++; next }
        m = (index("JanFebMarAprMayJunJulAugSepOctNovDec", substr(ts, 4, 3)) + 2) / 3
        if (m != int(m)) { bad++; next }
        printf "%s-%02d-%sT%s %s\n", substr(ts, 8, 4), int(m), substr(ts, 1, 2), substr(ts, 13, 8), $0
      }
      END { if (bad > 0) printf "skipped=%d\n", bad > "/dev/stderr" }'
    ;;
  missing)
    [ "$#" -eq 2 ] || usage
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/triage.XXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    sort -u -- "$1" >"$tmp/a"
    sort -u -- "$2" >"$tmp/b"
    comm -23 "$tmp/a" "$tmp/b"
    ;;
  safe)
    [ "$#" -eq 0 ] || usage
    tr -c '\11\12\40-\176' '?'
    ;;
  cat-all)
    [ "$#" -ge 1 ] || usage
    rc=0
    for f in "$@"; do
      magic=$(od -An -tx1 -N2 -- "$f" 2>/dev/null | tr -d ' ') || magic=
      if [ "$magic" = 1f8b ]; then
        gzip -cd -- "$f" || rc=1
      else
        cat -- "$f" || rc=1
      fi
    done
    exit "$rc"
    ;;
  *) usage ;;
esac
