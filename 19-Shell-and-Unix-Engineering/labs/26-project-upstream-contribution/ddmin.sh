#!/bin/sh
# ddmin.sh OUT INPUT CMD [ARG...]: shrink INPUT, one line at a time, to a file that still reproduces a failure.
# CMD ARG... CANDIDATE is run on every candidate; exit 0 means "the failure still reproduces".
# This is the ddmin algorithm of Zeller and Hildebrandt, "Simplifying and Isolating Failure-Inducing
# Input", IEEE TSE 28(2), 2002, at line granularity. The result is 1-minimal: removing any one more
# line makes the failure disappear. For n = 2 the complements equal the subsets, so they are not retested.
# Exit status: 0 done, 2 usage error or INPUT does not reproduce the failure.
set -u

if [ "$#" -lt 3 ]; then
  echo "usage: ddmin.sh OUT INPUT CMD [ARG...]" >&2
  exit 2
fi
out=$1
input=$2
shift 2

work=$(mktemp -d) || exit 2
trap 'rm -rf "$work"' 0
trap 'exit 2' 1 2 15

tests=0
# interesting CMD [ARG...]: run CMD ARG... on the candidate file.
interesting() {
  tests=$((tests + 1))
  "$@" "$work/cand" >/dev/null 2>&1 </dev/null
}

# lines FILE: the number of lines in FILE.
lines() {
  awk 'END { print NR }' "$1"
}

# slice FILE N I MODE: with MODE keep, chunk I (from 0) of N chunks of FILE; with MODE cut, the rest.
slice() {
  awk -v l="$len" -v n="$2" -v i="$3" -v mode="$4" '
    {
      lo = int(i * l / n)
      hi = int((i + 1) * l / n)
      inside = (NR > lo && NR <= hi)
      if ((mode == "keep" && inside) || (mode == "cut" && !inside)) print
    }' "$1"
}

cp "$input" "$work/cand" || exit 2
if ! interesting "$@"; then
  echo "ddmin.sh: the input does not reproduce the failure" >&2
  exit 2
fi
cp "$input" "$work/cur"
start=$(lines "$work/cur")

n=2
while :; do
  len=$(lines "$work/cur")
  [ "$len" -gt 1 ] || break
  [ "$n" -le "$len" ] || n=$len
  progress=0
  i=0
  while [ "$i" -lt "$n" ]; do
    slice "$work/cur" "$n" "$i" keep >"$work/cand"
    if interesting "$@"; then
      cp "$work/cand" "$work/cur"
      n=2
      progress=1
      break
    fi
    i=$((i + 1))
  done
  [ "$progress" -eq 0 ] || continue
  if [ "$n" -gt 2 ]; then
    i=0
    while [ "$i" -lt "$n" ]; do
      slice "$work/cur" "$n" "$i" cut >"$work/cand"
      if interesting "$@"; then
        cp "$work/cand" "$work/cur"
        n=$((n - 1))
        progress=1
        break
      fi
      i=$((i + 1))
    done
    [ "$progress" -eq 0 ] || continue
  fi
  [ "$n" -lt "$len" ] || break
  n=$((n * 2))
done

cp "$work/cur" "$out"
final=$(lines "$out")
echo "lines: $start -> $final"
echo "tests: $tests"
