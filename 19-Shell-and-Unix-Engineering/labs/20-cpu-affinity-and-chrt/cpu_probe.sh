#!/bin/sh
# cpu_probe.sh: convert between the two CPU-set notations the affinity tools use.
#
#   cpu_probe.sh list2mask LIST   "0-2,6" or "0-10:2" -> lowercase hex mask without 0x ("47")
#   cpu_probe.sh mask2list HEX    "0x32" or "ffffffff,ffffffff" -> kernel-style list ("1,4-5")
#
# The list grammar is taskset(1)'s --cpu-list: N, A-B, and A-B:STRIDE separated by commas.
# The hex form accepts a 0x prefix and the comma-separated 32-bit groups of /proc/PID/status.
# The output list puts every run of two or more CPUs in "a-b" form, as the kernel prints
# Cpus_allowed_list (vsnprintf %*pbl).
# Only POSIX awk is used (no bit operators, no gensub); set AWK to test another implementation.
# Exit status: 0 on success, 2 on bad usage or a malformed operand.

set -u

AWK=${AWK:-awk}
# AWK is a command plus arguments.
case ${ZSH_VERSION-} in
  '') ;;
  *) setopt SH_WORD_SPLIT ;;
esac
set -f

usage() {
  echo "usage: cpu_probe.sh list2mask LIST | mask2list HEX" >&2
  exit 2
}

list2mask() {
  # shellcheck disable=SC2086,SC2248 # AWK may be a command plus arguments, such as "busybox awk"
  ${AWK} -v list="$1" '
    BEGIN {
      n = split(list, tok, ",")
      if (n == 0) exit 2
      max = -1
      for (t = 1; t <= n; t++) {
        s = tok[t]
        stride = 1
        if (index(s, ":") > 0) {
          split(s, a, ":")
          s = a[1]
          stride = a[2]
        }
        if (index(s, "-") > 0) {
          split(s, r, "-")
          lo = r[1]
          hi = r[2]
        } else {
          lo = s
          hi = s
        }
        if (lo !~ /^[0-9]+$/ || hi !~ /^[0-9]+$/ || stride !~ /^[0-9]+$/) exit 2
        if (stride + 0 < 1 || hi + 0 < lo + 0) exit 2
        for (i = lo + 0; i <= hi + 0; i += stride + 0) {
          bit[i] = 1
          if (i > max) max = i
        }
      }
      digits = int(max / 4) + 1
      out = ""
      for (d = digits - 1; d >= 0; d--) {
        v = 0
        for (k = 0; k < 4; k++) {
          if (bit[4 * d + k] == 1) v += (k == 0 ? 1 : (k == 1 ? 2 : (k == 2 ? 4 : 8)))
        }
        out = out substr("0123456789abcdef", v + 1, 1)
      }
      print out
    }
  '
}

mask2list() {
  # shellcheck disable=SC2086,SC2248 # AWK may be a command plus arguments, such as "busybox awk"
  ${AWK} -v mask="$1" '
    BEGIN {
      m = tolower(mask)
      gsub(/,/, "", m)
      if (substr(m, 1, 2) == "0x") m = substr(m, 3)
      if (m == "" || m !~ /^[0-9a-f]+$/) exit 2
      len = length(m)
      w[0] = 1; w[1] = 2; w[2] = 4; w[3] = 8
      total = 4 * len
      for (p = 0; p < len; p++) {
        v = index("0123456789abcdef", substr(m, len - p, 1)) - 1
        for (k = 0; k < 4; k++) {
          if (int(v / w[k]) % 2 == 1) set[4 * p + k] = 1
        }
      }
      out = ""
      i = 0
      while (i < total) {
        if (set[i] != 1) { i++; continue }
        j = i
        while (j + 1 < total && set[j + 1] == 1) j++
        piece = (j == i) ? i "" : i "-" j
        out = (out == "") ? piece : out "," piece
        i = j + 1
      }
      print (out == "" ? "-" : out)
    }
  '
}

[ "$#" -eq 2 ] || usage
case $1 in
  list2mask) list2mask "$2" ;;
  mask2list) mask2list "$2" ;;
  *) usage ;;
esac
