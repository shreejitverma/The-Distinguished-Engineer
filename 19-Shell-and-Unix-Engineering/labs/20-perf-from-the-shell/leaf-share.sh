#!/bin/sh
# leaf-share: rank frames in folded stacks ("a;b;c COUNT") by share of total samples.
# Default is SELF share (the leaf frame), like `perf report --no-children`.
# -i gives INCLUSIVE share: every distinct frame in a stack is credited once per stack, so a
# recursive frame is not counted twice, like the Children column of `perf report --children`.
# Usage: leaf-share.sh [-i] [-n N] [FILE...]
# Output, tab separated and sorted by count then name: COUNT PERCENT FRAME
inclusive=0
limit=0
while getopts in: opt; do
  case $opt in
    i) inclusive=1 ;;
    n) limit=$OPTARG ;;
    *)
      printf 'usage: leaf-share.sh [-i] [-n N] [FILE...]\n' >&2
      exit 2
      ;;
  esac
done
shift $((OPTIND - 1))
case $limit in
  '' | *[!0-9]*)
    printf 'leaf-share: -n needs a non-negative integer\n' >&2
    exit 2
    ;;
  *) ;;
esac

awk -v inclusive="$inclusive" '
NF == 0 { next }
{
  n = $NF + 0
  stack = substr($0, 1, length($0) - length($NF) - 1)
  total += n
  m = split(stack, fr, ";")
  if (inclusive) {
    for (k in seen) delete seen[k]
    for (i = 1; i <= m; i++) {
      if (!(fr[i] in seen)) { seen[fr[i]] = 1; cnt[fr[i]] += n }
    }
  } else {
    cnt[fr[m]] += n
  }
}
END {
  if (total == 0) exit 0
  for (f in cnt) printf "%.0f\t%.1f\t%s\n", cnt[f], 100 * cnt[f] / total, f
}
' "$@" | LC_ALL=C sort -t "$(printf '\t')" -k1,1nr -k3,3 | {
  if [ "$limit" -gt 0 ]; then head -n "$limit"; else cat; fi
}
