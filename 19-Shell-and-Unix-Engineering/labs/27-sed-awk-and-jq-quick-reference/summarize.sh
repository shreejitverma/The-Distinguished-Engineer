#!/bin/sh
# summarize.sh LOGFILE: per-service request count, error count, and mean latency as one JSON array.
# Input lines: SERVICE STATUS LATENCY_MS (CRLF line ends, comment lines, and blank lines are tolerated).
# Four stages, each staged through a file so that a failing stage stops the script:
#   sed cleans the text, awk aggregates, sort fixes the order, jq shapes the JSON.
set -eu

[ "$#" -eq 1 ] || {
  echo "usage: summarize.sh LOGFILE" >&2
  exit 2
}
case $1 in
  -*) set -- "./$1" ;; # a name that starts with - must not be read as an option; an absolute path is untouched
  *) ;;
esac

work=$(mktemp -d "${TMPDIR:-/tmp}/summarize.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

cr=$(printf '\r')

# Stage 1 (sed): strip CR, drop comment lines and blank lines.
sed -e "s/${cr}\$//" -e '/^[[:space:]]*#/d' -e '/^[[:space:]]*$/d' "$1" >"$work/clean"

# Stage 2 (awk): one tab-separated row per service; a malformed latency is counted and reported on stderr.
awk '
  $3 !~ /^[0-9]+$/ { bad++; next }
  { n[$1]++; sum[$1] += $3; if ($2 >= 500) err[$1]++ }
  END {
    for (k in n) printf "%s\t%d\t%d\t%.1f\n", k, n[k], err[k], sum[k] / n[k]
    if (bad) printf "summarize: skipped %d malformed line(s)\n", bad > "/dev/stderr"
  }
' "$work/clean" >"$work/agg"

# Stage 3 (sort): for (k in n) has no defined order, so fix it explicitly in the C locale.
LC_ALL=C sort "$work/agg" >"$work/sorted"

# Stage 4 (jq): raw lines in, one compact JSON array out.
jq -R -n -c '[inputs | split("\t") | {service: .[0], requests: (.[1] | tonumber), errors: (.[2] | tonumber), mean_ms: (.[3] | tonumber)}]' "$work/sorted"
