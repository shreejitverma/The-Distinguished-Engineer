#!/bin/sh
# bisect-run.sh TEST DIR: find the first bad version among DIR/v*.sh by binary search.
# TEST is run as "TEST VERSION_FILE" and follows the git bisect run protocol:
#   exit 0 = good, 125 = cannot be tested (skip), 1-127 except 125 = bad, 128 and above = abort.
# Unlike git, this script also tests both endpoints first, so a mistyped TEST (exit 127, which the
# protocol counts as bad) cannot silently blame the oldest version.
# Exit status: 0 found, 1 only skipped versions remain, 2 usage error or bad endpoints, 3 aborted.
set -u

if [ "$#" -ne 2 ]; then
  echo "usage: bisect-run.sh TEST DIR" >&2
  exit 2
fi
test_cmd=$1
dir=$2

work=$(mktemp -d) || exit 2
trap 'rm -rf "$work"' 0
trap 'exit 2' 1 2 15

for f in "$dir"/v*.sh; do
  [ -e "$f" ] && printf '%s\n' "$f"
done >"$work/list"
n=$(awk 'END { print NR }' "$work/list")
if [ "$n" -lt 2 ]; then
  echo "bisect-run.sh: need at least two versions in $dir" >&2
  exit 2
fi

# vname INDEX: set vn to the file name of version INDEX (1 is the oldest).
vname() {
  f=$(sed -n "${1}p" "$work/list")
  vn=${f##*/}
}

tests=0
# run_one INDEX: run TEST on version INDEX; sets rc and verdict (good, bad or skip).
run_one() {
  vfile=$(sed -n "${1}p" "$work/list")
  "$test_cmd" "$vfile" >/dev/null 2>&1 </dev/null
  rc=$?
  tests=$((tests + 1))
  case $rc in
    0) verdict=good ;;
    125) verdict=skip ;;
    *)
      if [ "$rc" -ge 128 ]; then
        printf 'abort: test exited with status %s (>= 128) on %s\n' "$rc" "${vfile##*/}"
        exit 3
      fi
      verdict=bad
      ;;
  esac
  printf '  %s %s (exit %s)\n' "${vfile##*/}" "$verdict" "$rc"
}

echo "endpoints"
run_one 1
if [ "$verdict" != good ]; then
  vname 1
  printf 'error: oldest version %s is not good (exit %s)\n' "$vn" "$rc"
  exit 2
fi
run_one "$n"
if [ "$verdict" != bad ]; then
  vname "$n"
  printf 'error: newest version %s is not bad (exit %s)\n' "$vn" "$rc"
  exit 2
fi
endpoint_tests=$tests

echo "search"
lo=1
hi=$n
while [ $((hi - lo)) -gt 1 ]; do
  mid=$((lo + (hi - lo) / 2))
  idx=
  d=0
  # the untested version nearest the middle: mid, mid+1, mid-1, mid+2, ...
  while [ -z "$idx" ] && [ "$d" -lt $((hi - lo)) ]; do
    for c in $((mid + d)) $((mid - d)); do
      if [ "$c" -gt "$lo" ] && [ "$c" -lt "$hi" ] && [ ! -e "$work/skip.$c" ]; then
        idx=$c
        break
      fi
    done
    d=$((d + 1))
  done
  [ -n "$idx" ] || break
  run_one "$idx"
  case $verdict in
    good) lo=$idx ;;
    bad) hi=$idx ;;
    *) : >"$work/skip.$idx" ;;
  esac
done

if [ $((hi - lo)) -le 1 ]; then
  vname "$hi"
  echo "first bad: $vn"
  final=0
else
  vname $((lo + 1))
  first=$vn
  vname "$hi"
  echo "first bad is one of $((hi - lo)) versions: $first .. $vn"
  final=1
fi
echo "tests: $((tests - endpoint_tests)) bisect + $endpoint_tests endpoint"
exit "$final"
