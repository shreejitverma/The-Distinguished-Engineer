#!/bin/sh
# lcdemo: small probes for the LC_ALL=C note; each mode prints one line computed from real commands.
# Usage:
#   lcdemo.sh comm-mismatch DIR   sort -f order fed to a byte-comparing comm: common lines are lost
#   lcdemo.sh comm-consistent DIR the same data sorted and compared in one collation: nothing is lost
#   lcdemo.sh scope               a prefix assignment is visible to one child only; an unexported one to none
# DIR must be an existing scratch directory owned by the caller; the script only creates files in it.
set -eu

mode=${1:?usage: lcdemo.sh MODE [DIR]}

# count_common DIR: number of lines comm -12 reports for DIR/f1 and DIR/f2, reading raw bytes
count_common() {
  LC_ALL=C comm -12 "$1/f1" "$1/f2" >"$1/common" 2>/dev/null || true
  n_common=$(wc -l <"$1/common")
  printf '%s\n' "$((n_common))"
}

# report DIR: print the first file as one line and the common-line count of the two files
report() {
  list=$(tr '\n' ' ' <"$1/f1")
  n=$(count_common "$1")
  printf 'f1=%s common=%s\n' "${list% }" "$n"
}

case $mode in
  comm-mismatch)
    dir=${2:?DIR required}
    # sort -f is a case-folding order, the same shape of mismatch a collating locale produces.
    printf 'a\nB\nc\nD\n' | LC_ALL=C sort -f >"$dir/f1"
    printf 'B\nD\n' >"$dir/f2"
    report "$dir"
    ;;
  comm-consistent)
    dir=${2:?DIR required}
    printf 'a\nB\nc\nD\n' | LC_ALL=C sort >"$dir/f1"
    printf 'B\nD\n' | LC_ALL=C sort >"$dir/f2"
    report "$dir"
    ;;
  scope)
    unset LC_ALL
    during=$(LC_ALL=C printenv LC_ALL) || during=none
    after=$(printenv LC_ALL) || after=none
    LC_ALL=C
    unexported=$(printenv LC_ALL) || unexported=none
    export LC_ALL
    exported=$(printenv LC_ALL) || exported=none
    printf 'during=%s after=%s unexported=%s exported=%s\n' "$during" "$after" "$unexported" "$exported"
    ;;
  *)
    echo "lcdemo.sh: unknown mode: $mode" >&2
    exit 2
    ;;
esac
