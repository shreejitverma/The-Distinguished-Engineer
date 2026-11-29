#!/bin/sh
# cpulist: set algebra on Linux CPU lists such as "0-3,8".
# Usage: cpulist.sh norm LIST | count LIST | and LIST LIST | sub LIST LIST
# Prints a normalized list (sorted, merged ranges; empty for the empty set) or a count.
# Exit status: 0 ok, 2 usage error or an invalid list.
# The awk command is ${CPULIST_AWK:-awk} so a test can run every awk implementation.
LC_ALL=C
export LC_ALL
unset IFS

usage() {
  printf 'usage: cpulist.sh norm LIST | count LIST | and LIST LIST | sub LIST LIST\n' >&2
  exit 2
}

op=${1-}
case $op in
  norm | count)
    [ "$#" -eq 2 ] || usage
    ;;
  and | sub)
    [ "$#" -eq 3 ] || usage
    ;;
  *) usage ;;
esac

${CPULIST_AWK:-awk} -v op="$op" -v a="$2" -v b="${3-}" '
function expand(s, set,    n, parts, i, p, r, lo, hi, k) {
  n = split(s, parts, ",")
  for (i = 1; i <= n; i++) {
    p = parts[i]
    gsub(/[ \t]/, "", p)
    if (p == "") continue
    if (p ~ /^[0-9]+$/) {
      set[p + 0] = 1
    } else if (p ~ /^[0-9]+-[0-9]+$/) {
      split(p, r, "-")
      lo = r[1] + 0
      hi = r[2] + 0
      if (lo > hi) { bad = 1; return }
      for (k = lo; k <= hi; k++) set[k] = 1
    } else {
      bad = 1
      return
    }
  }
}
function render(set,    k, max, out, start, prev, run) {
  max = -1
  for (k in set) if ((k + 0) > max) max = k + 0
  out = ""
  start = -1
  for (k = 0; k <= max + 1; k++) {
    if (k <= max && (k in set)) {
      if (start < 0) start = k
      prev = k
    } else if (start >= 0) {
      run = (start == prev) ? start : start "-" prev
      out = (out == "") ? run : out "," run
      start = -1
    }
  }
  return out
}
function size(set,    k, n) {
  n = 0
  for (k in set) n++
  return n
}
BEGIN {
  bad = 0
  expand(a, A)
  if (!bad && (op == "and" || op == "sub")) expand(b, B)
  if (bad) {
    print "cpulist: invalid CPU list" > "/dev/stderr"
    exit 2
  }
  if (op == "count") { print size(A); exit 0 }
  if (op == "and") {
    for (k in A) if (k in B) R[k] = 1
  } else if (op == "sub") {
    for (k in A) if (!(k in B)) R[k] = 1
  } else {
    for (k in A) R[k] = 1
  }
  print render(R)
}'
