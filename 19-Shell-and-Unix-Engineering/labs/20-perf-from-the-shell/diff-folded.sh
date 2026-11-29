#!/bin/sh
# diff-folded: join two folded-stack files on the stack and print "STACK BEFORE AFTER",
# with 0 for a stack missing from one side. With -n, scale BEFORE so both runs have the same
# total sample count first, so runs of different length compare fairly.
# Usage: diff-folded.sh [-n] BEFORE AFTER
normalize=0
while getopts n opt; do
  case $opt in
    n) normalize=1 ;;
    *)
      printf 'usage: diff-folded.sh [-n] BEFORE AFTER\n' >&2
      exit 2
      ;;
  esac
done
shift $((OPTIND - 1))
if [ "$#" -ne 2 ]; then
  printf 'usage: diff-folded.sh [-n] BEFORE AFTER\n' >&2
  exit 2
fi
for f in "$1" "$2"; do
  if [ ! -r "$f" ]; then
    printf 'diff-folded: cannot read %s\n' "$f" >&2
    exit 2
  fi
done

# Tag every line with its side so an empty or identical file cannot confuse the join.
{
  sed 's/^/B /' "$1"
  sed 's/^/A /' "$2"
} | awk -v normalize="$normalize" '
NF < 3 { next }
{
  n = $NF + 0
  stack = substr($0, 3, length($0) - 2 - length($NF) - 1)
  if ($1 == "B") { before[stack] += n; tb += n } else { after[stack] += n; ta += n }
  seen[stack] = 1
}
END {
  scale = 1
  if (normalize && tb > 0) scale = ta / tb
  for (s in seen) printf "%s %.0f %.0f\n", s, before[s] * scale, after[s] + 0
}
' | LC_ALL=C sort
