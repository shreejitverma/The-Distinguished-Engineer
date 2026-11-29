#!/bin/sh
# classify.sh LOG: turn the per-stage lines written by `iotool timed` into a table and a verdict.
#   busy = (user+sys CPU) / wall for the stage
#   busy >= 0.80 -> cpu-bound; busy < 0.20 -> blocked; otherwise mixed
#   overlap = sum of stage CPU / pipeline wall (wall = last end - first start); > 1 means stages ran in parallel
# Usage errors exit 2.
set -eu
log=${1:?usage: classify.sh LOG}
test -s "$log" || {
  echo "classify.sh: $log is missing or empty" >&2
  exit 2
}
awk '
  {
    for (i = 1; i <= NF; i++) {
      split($i, kv, "=")
      v[kv[1]] = kv[2]
    }
    n++
    label[n] = v["label"]
    wall[n] = (v["end_us"] - v["start_us"]) / 1000
    cpu[n] = v["cpu_us"] / 1000
    st[n] = v["status"]
    sg[n] = v["signal"]
    if (n == 1 || v["start_us"] + 0 < first + 0) first = v["start_us"]
    if (n == 1 || v["end_us"] + 0 > last + 0) last = v["end_us"]
    total += v["cpu_us"] / 1000
  }
  END {
    printf "%-10s %8s %8s %5s  %-9s %s\n", "stage", "wall_ms", "cpu_ms", "busy", "verdict", "exit"
    best = 0
    for (i = 1; i <= n; i++) {
      busy = (wall[i] > 0) ? cpu[i] / wall[i] : 0
      verdict = (busy >= 0.80) ? "cpu-bound" : ((busy < 0.20) ? "blocked" : "mixed")
      printf "%-10s %8d %8d %5.2f  %-9s %s\n", label[i], wall[i], cpu[i], busy, verdict, st[i]
      if (busy > bestbusy || i == 1) {
        bestbusy = busy
        best = i
        bestverdict = verdict
      }
    }
    pw = (last - first) / 1000
    printf "pipeline wall_ms=%d cpu_ms=%d overlap=%.2f\n", pw, total, (pw > 0) ? total / pw : 0
    if (bestverdict == "cpu-bound")
      printf "bottleneck: %s (cpu-bound)\n", label[best]
    else if (bestverdict == "mixed")
      printf "bottleneck: %s (mixed)\n", label[best]
    else
      print "bottleneck: none is busy (every stage waits on I/O, a timer, or a peer)"
  }
' "$log"
