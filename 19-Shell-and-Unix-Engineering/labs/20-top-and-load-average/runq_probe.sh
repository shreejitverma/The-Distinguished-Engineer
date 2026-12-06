#!/bin/sh
# runq_probe: show that /proc/loadavg field 4 counts runnable tasks as they appear.
# Starts N CPU-bound awk processes and reports the largest runnable count seen in the first
# three seconds; the reader itself is runnable while it reads, so N busy loops give at least N+1.
# Where /proc/loadavg does not exist (macOS, BSD) it prints "unavailable".
# Usage: runq_probe.sh N
# Example on Linux: runq_probe.sh 3  ->  max_runnable=4
set -eu

n=${1:-}
case $n in
  '' | *[!0-9]*)
    echo "usage: runq_probe.sh N" >&2
    exit 2
    ;;
  *) ;;
esac

if [ ! -r /proc/loadavg ]; then
  echo unavailable
  exit 0
fi

# The busy children live in the positional parameters, so every shell (native zsh included)
# sees one word per PID; ${1+"$@"} keeps posh's set -u from rejecting an empty "$@".
cleanup() {
  for p in ${1+"$@"}; do
    kill -9 "$p" || true
  done
  wait || true
}
set --
trap 'cleanup ${1+"$@"} 2>/dev/null' EXIT

i=0
while [ "$i" -lt "$n" ]; do
  awk 'BEGIN { for (i = 0; i < 4000000000; i++) ; }' &
  set -- ${1+"$@"} "$!"
  i=$((i + 1))
done

max=0
tries=30
while [ "$tries" -gt 0 ]; do
  read -r _ _ _ rq _ </proc/loadavg
  cur=${rq%%/*}
  [ "$cur" -gt "$max" ] && max=$cur
  [ "$max" -gt "$n" ] && break
  tries=$((tries - 1))
  sleep 0.1
done
echo "max_runnable=$max"
