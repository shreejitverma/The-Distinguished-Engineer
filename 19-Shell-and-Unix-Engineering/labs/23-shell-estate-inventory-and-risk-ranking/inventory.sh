#!/bin/sh
# inventory.sh: inventory and risk-rank the shell estate under a directory.
# usage: inventory.sh [-n N] ROOT [META]
#   -n N  print only the top N rows (the summary still counts everything)
#   META  optional TSV of runtime evidence: path, user, runs_per_day, owner
# Environment: AWK names the awk to use (default awk); TMPDIR holds the scratch directory.
set -eu

usage() {
  echo "usage: inventory.sh [-n N] ROOT [META]" >&2
  exit 2
}

limit=0
while getopts n: opt; do
  case $opt in
    n) limit=$OPTARG ;;
    *) usage ;;
  esac
done
shift $((OPTIND - 1))
case $limit in
  '' | *[!0-9]*) usage ;;
  *) ;;
esac
if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  usage
fi

root=$1
meta=
if [ "$#" -eq 2 ]; then
  meta=$2
fi
while :; do
  case $root in
    */) root=${root%/} ;;
    *) break ;;
  esac
done
if [ -z "$root" ] || [ ! -d "$root" ]; then
  echo "inventory.sh: not a directory (or refusing to scan /): $1" >&2
  exit 2
fi
if [ -n "$meta" ] && [ ! -r "$meta" ]; then
  echo "inventory.sh: cannot read META file: $meta" >&2
  exit 2
fi

case $0 in
  */*) here=${0%/*} ;;
  *) here=. ;;
esac
awk=${AWK:-awk}
tab=$(printf '\t')

tmp=$(mktemp -d "${TMPDIR:-/tmp}/inventory.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
: >"$tmp/raw"

INV_ROOT=$root
INV_META=$meta
export INV_ROOT INV_META

# Two passes so the classifier knows the execute bit; -exec test -r keeps one unreadable file
# from aborting a whole awk batch (awk stops at the first file it cannot open).
find "$root" -name .git -prune -o -type f -perm -100 -exec test -r {} \; \
  -exec "$awk" -v X=1 -f "$here/inventory.awk" {} + >>"$tmp/raw"
find "$root" -name .git -prune -o -type f ! -perm -100 -exec test -r {} \; \
  -exec "$awk" -v X=0 -f "$here/inventory.awk" {} + >>"$tmp/raw"
unread=$(find "$root" -name .git -prune -o -type f ! -exec test -r {} \; -print | "$awk" 'END { print NR }')

LC_ALL=C sort -t "$tab" -k1,1nr -k2,2 "$tmp/raw" >"$tmp/sorted"

# The report reads the sorted records; all counting happens here so the summary comes first.
# shellcheck disable=SC2016 # the awk program is single-quoted on purpose
"$awk" -v limit="$limit" -v unread="$unread" -v hasmeta="${meta:+1}" '
function keys(arr, out,   k, n, i, j, t) {
  n = 0
  for (k in arr) out[++n] = k
  for (i = 2; i <= n; i++) {
    t = out[i]
    for (j = i - 1; j >= 1 && out[j] > t; j--) out[j + 1] = out[j]
    out[j + 1] = t
  }
  return n
}
function listing(arr,   ks, n, i, s) {
  n = keys(arr, ks)
  if (n == 0) return "none"
  s = ""
  for (i = 1; i <= n; i++) s = s (i > 1 ? " " : "") ks[i] "=" arr[ks[i]]
  return s
}
BEGIN { FS = "\t" }
{
  if ($1 == 0) {
    foreign[$7]++
    next
  }
  n++
  row[n] = $0
  dial[$7]++
  tiers[$3]++
  m = split($10, fl, ",")
  for (i = 1; i <= m; i++) if (fl[i] != "-") flagc[fl[i]]++
}
END {
  printf "# scripts: %d\n", n
  printf "# non-shell interpreters: %s\n", listing(foreign)
  printf "# unreadable (not scanned): %d\n", unread
  printf "# by dialect: %s\n", listing(dial)
  printf "# by tier: critical=%d high=%d medium=%d low=%d\n", tiers["critical"], tiers["high"], tiers["medium"], tiers["low"]
  printf "# by flag: %s\n", listing(flagc)
  if (hasmeta == "") print "# exposure: no META given, so owner, user and runs_per_day are not scored"
  if (n == 0) exit 0
  printf "rank\tscore\ttier\tF\tI\tkind\tdialect\tvia\tsloc\tflags\tpath\n"
  shown = (limit > 0 && limit < n) ? limit : n
  for (i = 1; i <= shown; i++) {
    split(row[i], c, "\t")
    printf "%d\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n", i, c[1], c[3], c[4], c[5], c[6], c[7], c[8], c[9], c[10], c[2]
  }
  if (shown < n) printf "# showing top %d of %d; rerun without -n for all\n", shown, n
}
' "$tmp/sorted"
