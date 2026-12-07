#!/bin/sh
# strace-triage: summarize an strace log so the first read is a table, not 40,000 lines.
# Usage: strace-triage.sh [-t SECS] [-n N] [FILE]     (FILE defaults to standard input)
#   -t SECS  a call whose -T time is at least SECS is listed as slow (default 0.1)
#   -n N     show at most N rows per section (default 10)
# Environment: AWK names the awk to use (default awk); it is shell words, a command plus arguments.
# Reads the text format of `strace -f -T` with any of -tt, -ttt, -r or no timestamp, from `-o FILE`
# (pid prefix "4101  ") or from stderr ("[pid  4101] "). Joins "<unfinished ...>" with its
# "<... name resumed>" line per pid. The first quoted string of a path-taking call is its path;
# a backslash-escaped quote inside a path is not unescaped.
# The -T time is wall time inside the call, so a blocking call (futex, poll, nanosleep) is long by design.
# Exit status: 0 on success, 2 on a usage error or an unreadable file.
thr=0.1
top=10
while getopts t:n: opt; do
  case $opt in
    t) thr=$OPTARG ;;
    n) top=$OPTARG ;;
    *)
      printf 'usage: strace-triage.sh [-t SECS] [-n N] [FILE]\n' >&2
      exit 2
      ;;
  esac
done
shift $((OPTIND - 1))
case $thr in
  "" | *[!0-9.]*)
    printf 'strace-triage: -t wants a number of seconds, got %s\n' "$thr" >&2
    exit 2
    ;;
  *) ;;
esac
case $top in
  "" | *[!0-9]*)
    printf 'strace-triage: -n wants a count, got %s\n' "$top" >&2
    exit 2
    ;;
  *) ;;
esac
if [ "$#" -gt 1 ]; then
  printf 'usage: strace-triage.sh [-t SECS] [-n N] [FILE]\n' >&2
  exit 2
fi
if [ "$#" -eq 1 ] && [ ! -r "$1" ]; then
  printf 'strace-triage: cannot read %s\n' "$1" >&2
  exit 2
fi

# Stage 1 parses and aggregates; each output row is TAG, TAB, sort key, TAB, fields.
# A sort key of 10^14 minus the value makes an ascending C-locale sort rank the largest first,
# and the "~" placeholder row of each section sorts after its real rows.
# shellcheck disable=SC2016 # the awk program is single-quoted on purpose
parse='
function usec(s,   p, sec, frac) {
  p = index(s, ".")
  if (p == 0) return s * 1000000
  sec = substr(s, 1, p - 1) + 0
  frac = substr(substr(s, p + 1) "000000", 1, 6)
  return sec * 1000000 + frac
}
function firstquoted(s,   q, r, q2) {
  q = index(s, "\"")
  if (q == 0) return ""
  r = substr(s, q + 1)
  q2 = index(r, "\"")
  if (q2 == 0) return ""
  return substr(r, 1, q2 - 1)
}
function done(pid, name, rest, path,   n, parts, ret, e, us) {
  n = split(rest, parts, " = ")
  if (n < 2) { unparsed++; return }
  ret = parts[n]
  us = 0
  if (match(ret, /<[0-9]+(\.[0-9]+)?>$/)) us = usec(substr(ret, RSTART + 1, RLENGTH - 2))
  calls[name]++
  total++
  tot[name] += us
  if (us > mx[name]) mx[name] = us
  e = ""
  if (ret ~ /^-1 E[A-Z0-9]+/) {
    e = substr(ret, 4)
    sub(/[^A-Z0-9].*$/, "", e)
    errs[name]++
    nerr++
    en[e]++
    if (path != "" && (name in pathcall)) fp[e "\t" name "\t" path]++
  }
  if (us >= thr * 1000000) {
    nslow++
    slow[nslow] = sprintf("%015.0f\t%s\t%s\t%s", 100000000000000 - us, pid, name, us)
  }
}
BEGIN {
  split("open openat openat2 stat lstat newfstatat fstatat64 statx access faccessat faccessat2 execve readlink readlinkat chdir unlink unlinkat mkdir mkdirat rename renameat connect", pc, " ")
  for (i in pc) pathcall[pc[i]] = 1
}
{
  s = $0
  sub(/^ +/, "", s)
  if (s == "") next
  pid = "-"
  if (match(s, /^\[pid +[0-9]+\] +/)) {
    p = substr(s, 1, RLENGTH); s = substr(s, RLENGTH + 1)
    gsub(/[^0-9]/, "", p); pid = p
  } else if (match(s, /^[0-9]+ +/)) {
    p = substr(s, 1, RLENGTH); s = substr(s, RLENGTH + 1)
    gsub(/[^0-9]/, "", p); pid = p
  }
  sub(/^ +/, "", s)
  if (match(s, /^[0-9]+[:.][0-9:.]+ +/)) s = substr(s, RLENGTH + 1)
  seenpid[pid] = 1
  if (s ~ /^\+\+\+ /) {
    ex++
    exl[ex] = pid "\t" s
    next
  }
  if (s ~ /^--- SIG/) {
    nsig++
    split(s, w, " ")
    sg[w[2]]++
    next
  }
  if (match(s, /^<\.\.\. [A-Za-z0-9_]+ resumed>/)) {
    name = substr(s, 6, RLENGTH - 14)
    rest = substr(s, RLENGTH + 1)
    done(pid, name, rest, upath[pid])
    upath[pid] = ""
    next
  }
  if (match(s, /^[a-z_0-9]+\(/)) {
    name = substr(s, 1, RLENGTH - 1)
    if (s ~ /<unfinished \.\.\.>$/) {
      upath[pid] = firstquoted(s)
      next
    }
    done(pid, name, s, firstquoted(s))
    next
  }
  unparsed++
}
END {
  for (p in seenpid) npid++
  printf "A\t0\t%d\t%d\t%d\t%d\t%d\n", total, nerr, npid, nsig, unparsed
  for (n in calls) printf "B\t%015.0f\t%s\t%d\t%d\t%.0f\t%.0f\n", 100000000000000 - tot[n], n, calls[n], errs[n], tot[n], mx[n]
  print "B\t~"
  for (e in en) printf "C\t%015.0f\t%s\t%d\n", 100000000000000 - en[e], e, en[e]
  print "C\t~"
  for (k in fp) printf "D\t%015.0f\t%s\t%d\n", 100000000000000 - fp[k], k, fp[k]
  print "D\t~"
  for (i = 1; i <= nslow; i++) print "E\t" slow[i]
  print "E\t~"
  for (g in sg) printf "F\t%015.0f\t%s\t%d\n", 100000000000000 - sg[g], g, sg[g]
  print "F\t~"
  for (i = 1; i <= ex; i++) printf "G\t%015d\t%s\n", i, exl[i]
  print "G\t~"
}'

# Stage 2 formats the sorted rows: headers, "(none)" for an empty section, "+K more" past -n.
# shellcheck disable=SC2016 # the awk program is single-quoted on purpose
render='
BEGIN { FS = "\t"; limit = top + 0 }
function sec(us,   s) {
  s = int(us / 1000000)
  return sprintf("%d.%06d", s, us - s * 1000000)
}
function closesection() {
  if (last != "" && more > 0) printf "  +%d more\n", more
}
{
  tag = $1
  if (tag != last) {
    closesection()
    last = tag; shown = 0; more = 0
    if (tag == "B") print "== syscalls by total time (s)"
    else if (tag == "C") print "== errors by errno"
    else if (tag == "D") print "== failed path calls (errno syscall count path)"
    else if (tag == "E") print "== slow calls (>= " thr " s: time pid syscall)"
    else if (tag == "F") print "== signals received"
    else if (tag == "G") print "== process exits"
  }
  if ($2 == "~") {
    if (shown == 0) print "  (none)"
    next
  }
  if (tag == "A") {
    printf "summary: calls=%d errors=%d pids=%d signals=%d unparsed=%d\n", $3, $4, $5, $6, $7
    next
  }
  if (tag != "G" && shown >= limit) { more++; next }
  shown++
  if (tag == "B") printf "  %-18s calls=%-5d errors=%-4d total=%s max=%s\n", $3, $4, $5, sec($6), sec($7)
  else if (tag == "C") printf "  %-12s %d\n", $3, $4
  else if (tag == "D") printf "  %-8s %-10s %d %s\n", $3, $4, $6, $5
  else if (tag == "E") printf "  %s pid=%s %s\n", sec($5), $3, $4
  else if (tag == "F") printf "  %-10s %d\n", $3, $4
  else if (tag == "G") printf "  pid=%s %s\n", $3, $4
}
END { closesection() }'

awk_cmd=${AWK:-awk}
# run_awk ARG...: run AWK, which is shell words such as "busybox awk", with ARG... appended.
# eval splits the words in every shell, native zsh included, which does not split $awk_cmd.
run_awk() {
  eval "$awk_cmd"' "$@"'
}
if [ "$#" -eq 1 ]; then
  run_awk -v thr="$thr" "$parse" "$1"
else
  run_awk -v thr="$thr" "$parse"
fi | LC_ALL=C sort | run_awk -v top="$top" -v thr="$thr" "$render"
