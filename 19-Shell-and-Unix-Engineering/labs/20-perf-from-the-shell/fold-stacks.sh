#!/bin/sh
# fold-stacks: collapse `perf script` call-graph samples into folded stacks, one line per distinct
# stack: "comm;root;...;leaf COUNT". A POSIX awk rewrite of the core of FlameGraph's
# stackcollapse-perf.pl (header parsing, leaf-first to root-first reversal, offset stripping,
# [unknown] naming, parenthesis tidying), simplified: no --inline, --kernel, --jit or Java tidying.
# Usage: fold-stacks.sh [-p | -t] [-e EVENT] [FILE...]
#   -p  name the root frame comm-PID      -t  name it comm-PID/TID
#   -e  keep only samples of EVENT (default: the first event seen, as stackcollapse-perf.pl does)
# Reads standard input when no FILE is given. Output is sorted bytewise.
mode=plain
event=
while getopts pte: opt; do
  case $opt in
    p) mode=pid ;;
    t) mode=tid ;;
    e) event=$OPTARG ;;
    *)
      printf 'usage: fold-stacks.sh [-p | -t] [-e EVENT] [FILE...]\n' >&2
      exit 2
      ;;
  esac
done
shift $((OPTIND - 1))

awk -v mode="$mode" -v want="$event" '
function flush(   key) {
  if (insample && !skip) {
    key = pname
    if (stack != "") key = key ";" stack
    total[key] += period
  }
  insample = 0; skip = 0; stack = ""
}
/^[ \t]*$/ { flush(); next }
/^[^ \t]/ {
  flush()
  t = 0
  for (i = 2; i <= NF; i++) {
    if ($i ~ /^[0-9]+\.[0-9]+:$/) { t = i; break }
  }
  p = t - 1
  if (t > 0 && $p ~ /^\[[0-9]+\]$/) p--
  if (t == 0 || t == NF || p < 2 || $p !~ /^[0-9]+(\/[0-9]+)?$/) { skip = 1; insample = 1; next }
  ev = $NF
  sub(/:$/, "", ev)
  if (want == "") want = ev
  if (ev != want) { skip = 1; insample = 1; next }
  period = 1
  if (NF - t >= 2 && $(NF - 1) ~ /^[0-9]+$/) period = $(NF - 1) + 0
  comm = $1
  for (i = 2; i < p; i++) comm = comm "_" $i
  if (index($p, "/") > 0) {
    split($p, id, "/")
    pid = id[1]; tid = id[2]
  } else {
    pid = "?"; tid = $p
  }
  pname = comm
  if (mode == "pid") pname = comm "-" pid
  if (mode == "tid") pname = comm "-" pid "/" tid
  insample = 1
  next
}
{
  if (skip || !insample) next
  line = $0
  sub(/^[ \t]+/, "", line)
  sub(/^[^ \t]+[ \t]+/, "", line)
  idx = 0
  for (k = length(line) - 1; k > 0; k--) {
    if (substr(line, k, 2) == " (") { idx = k; break }
  }
  if (idx == 0) { sym = line; mod = "[unknown]" }
  else { sym = substr(line, 1, idx - 1); mod = substr(line, idx + 2); sub(/\)[ \t]*$/, "", mod) }
  sub(/\+0x[0-9a-f]+$/, "", sym)
  if (sym == "[unknown]") {
    if (mod != "[unknown]") { b = mod; sub(/.*\//, "", b); sym = "[" b "]" }
  } else {
    gsub(/;/, ":", sym)
    if (sym !~ /\.\(.*\)\./) sub(/\(.*/, "", sym)
  }
  if (stack == "") stack = sym
  else stack = sym ";" stack
}
END {
  flush()
  for (key in total) printf "%s %.0f\n", key, total[key]
}
' "$@" | LC_ALL=C sort
