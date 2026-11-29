#!/bin/sh
# respawn-throttle.sh EVENT...
#
# A model of the respawn throttle in sysvinit's init.c spawn() and fail_check()
# (slicer69/sysvinit master, as of 2026-11; MAXSPAWN 10, TESTTIME 120, SLEEPTIME 300 in src/init.h).
# Events are "sT" (init tries to spawn the entry at second T) and "cT" (init runs fail_check()
# at second T). One line is printed per event: "sT spawn" or "sT disabled", and "cT enabled"
# or "cT waiting". The state is count, tm and the FAILING flag of one inittab entry.

# Native zsh neither splits unquoted expansions nor tolerates an unmatched glob; sh mode fixes both.
if [ -n "${ZSH_VERSION-}" ]; then
  emulate -R sh
fi

if [ "$#" -eq 0 ]; then
  echo "Usage: $0 sT|cT ..." >&2
  exit 1
fi

awk -v events="$*" '
BEGIN {
  maxspawn = 10; testtime = 120; sleeptime = 300
  count = 0; tm = 0; failing = 0
  n = split(events, ev, " ")
  for (i = 1; i <= n; i++) {
    kind = substr(ev[i], 1, 1)
    t = substr(ev[i], 2) + 0
    if (kind == "s") {
      if (failing) { printf "s%d disabled\n", t; continue }
      if (tm + testtime > t) {
        count++
      } else {
        count = 0
        tm = t
      }
      if (count >= maxspawn) {
        failing = 1
        tm = t
        printf "s%d disabled\n", t
      } else {
        printf "s%d spawn\n", t
      }
    } else if (kind == "c") {
      if (failing && tm + sleeptime < t) {
        failing = 0; count = 0; tm = 0
        printf "c%d enabled\n", t
      } else {
        printf "c%d waiting\n", t
      }
    }
  }
}'
