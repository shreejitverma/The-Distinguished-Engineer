#!/bin/sh
# loadavg_sim: replay the Linux load-average arithmetic in fixed point with awk.
# Mirrors include/linux/sched/loadavg.h (FSHIFT 11, EXP_1 1884, EXP_5 2014, EXP_15 2037, calc_load())
# and the LOAD_INT/LOAD_FRAC formatting of fs/proc/loadavg.c.
# Usage:
#   loadavg_sim.sh constants
#       one line per window: NAME FIXED_EXP NEAREST_INT(2048*exp(-5/T)) EXACT_EXP
#   loadavg_sim.sh sim WINDOW START ACTIVE SECONDS
#       WINDOW is 1, 5 or 15 (minutes); START is the steady load the average starts at,
#       ACTIVE is the constant nr_running + nr_uninterruptible from then on, one sample per 5 s.
#       Prints: proc=<as /proc/loadavg shows it> sysinfo=<as busybox uptime shows it> fixed=<raw>
#       and exact=<float closed form START*e^-n + ACTIVE*(1-e^-n), where e^-n is the exact exp(-SECONDS/T)>.
# Example: loadavg_sim.sh sim 1 0 1 60  ->  proc=0.62 sysinfo=0.62 fixed=1273 exact=0.63
set -eu

mode=${1:-}
case $mode in
  constants | sim) ;;
  *)
    echo "usage: loadavg_sim.sh constants | sim WINDOW START ACTIVE SECONDS" >&2
    exit 2
    ;;
esac
[ "$mode" = sim ] && [ "$#" -ne 5 ] && {
  echo "usage: loadavg_sim.sh sim WINDOW START ACTIVE SECONDS" >&2
  exit 2
}

if [ "$mode" = constants ]; then
  awk 'BEGIN {
    split("1 5 15", w, " ")
    split("1884 2014 2037", e, " ")
    for (i = 1; i <= 3; i++) {
      x = exp(-5 / (60 * w[i]))
      printf "%dmin %d %d %.6f\n", w[i], e[i], int(2048 * x + 0.5), x
    }
  }'
  exit 0
fi

window=$2 start=$3 active=$4 seconds=$5
awk -v w="$window" -v start="$start" -v active="$active" -v secs="$seconds" '
BEGIN {
  FIXED_1 = 2048
  if (w == 1) e = 1884
  else if (w == 5) e = 2014
  else if (w == 15) e = 2037
  else { print "bad window" > "/dev/stderr"; exit 2 }
  load = int(start * FIXED_1 + 0.5)
  act = int(active * FIXED_1 + 0.5)
  for (t = 5; t <= secs; t += 5) {
    # calc_load(): newload = load*exp + active*(FIXED_1-exp), rounded up while rising, then / FIXED_1
    newload = load * e + act * (FIXED_1 - e)
    if (act >= load) newload += FIXED_1 - 1
    load = int(newload / FIXED_1)
  }
  # fs/proc/loadavg.c shows get_avenrun(.., FIXED_1/200, 0); sysinfo(2) and busybox uptime show it unrounded
  p = load + int(FIXED_1 / 200)
  printf "proc=%d.%02d sysinfo=%d.%02d fixed=%d exact=%.2f\n", \
    int(p / FIXED_1), int((p % FIXED_1) * 100 / FIXED_1), \
    int(load / FIXED_1), int((load % FIXED_1) * 100 / FIXED_1), \
    load, start * exp(-secs / (60 * w)) + active * (1 - exp(-secs / (60 * w)))
}'
