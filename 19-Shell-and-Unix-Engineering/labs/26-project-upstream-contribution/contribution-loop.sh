#!/bin/sh
# contribution-loop.sh WORKDIR: run the whole contribution loop on the toy tool and print a transcript.
#   1 history   64 versions of tsvcol; the read/IFS rewrite lands in v41
#   2 bisect    find the first bad version with the git bisect run protocol
#   3 minimize  shrink a 200-line input that shows the bug to the lines that matter
#   4 test      the regression test must fail on the buggy tool and pass on the fix
#   5 patch     the fix as a unified diff must have no whitespace errors
#   6 message   the commit message must follow the project rules
set -u

w=$1
case $0 in
  */*) dir=${0%/*} ;;
  *) dir=. ;;
esac
mkdir -p "$w"

# step SCRIPT [ARG...]: run a sibling script under the shell that runs this one.
step() {
  script=$1
  shift
  # shellcheck disable=SC2086,SC2248 # LAB_SHELL may be a command plus options such as "zsh --emulate sh"
  ${LAB_SHELL:-sh} "$dir/$script" "$@"
}

echo "== 1. history: 64 versions, the bug lands in v41"
step mkhistory.sh "$w/hist" 64 41 || exit 1
step mkhistory.sh "$w/fix" 1 2 || exit 1

echo "== 2. bisect"
step bisect-run.sh "$dir/probe-tsvcol.sh" "$w/hist" || exit 1

echo "== 3. minimize"
awk 'BEGIN {
  for (i = 1; i <= 200; i++) {
    if (i == 77 || i == 143) printf "k%d\t\tz\n", i
    else printf "k%d\tv%d\tz\n", i, i
  }
}' >"$w/big.tsv"
step ddmin.sh "$w/min.tsv" "$w/big.tsv" "$dir/repro-tsvcol.sh" "$w/hist/v41.sh" 3 || exit 1
printf 'minimal input: '
awk '{ gsub("\t", "<TAB>"); print }' "$w/min.tsv"

echo "== 4. regression test"
step regress-check.sh "$dir/test-tsvcol.sh" "$w/hist/v64.sh" "$w/fix/v01.sh" || exit 1

echo "== 5. patch"
diff -u "$w/hist/v64.sh" "$w/fix/v01.sh" >"$w/fix.patch"
[ "$?" -le 1 ] || exit 1
step diffcheck.sh "$w/fix.patch" || exit 1

echo "== 6. commit message"
cat >"$w/message.txt" <<'MSG'
tsvcol: split columns with awk, not read

The read-based version splits on IFS. A tab is IFS white space, so
consecutive tabs merge into one separator and an empty column vanishes:
column 3 of "a<TAB><TAB>c" printed an empty line instead of "c".
Split with awk and a literal tab, which keeps empty fields.

Fixes: 3f9a1c0b7d2e ("tsvcol: parse columns with read")
Signed-off-by: A. Contributor <contributor@example.com>
MSG
step msglint.sh -s "$w/message.txt" || exit 1
