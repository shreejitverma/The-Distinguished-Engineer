#!/bin/sh
# loadavg_read: print the system load averages from the best source this host offers.
# Usage: loadavg_read.sh [triple|source]
#   triple   print "L1 L5 L15" (default)
#   source   print which source was used: proc (/proc/loadavg), sysctl (vm.loadavg) or uptime
# Example: loadavg_read.sh  ->  0.52 0.58 0.59
set -eu

here=$(dirname "$0")
parse="$here/loadavg_parse.sh"
export LC_ALL=C

if [ -r /proc/loadavg ]; then
  src=proc
elif command -v sysctl >/dev/null 2>&1 && sysctl -n vm.loadavg >/dev/null 2>&1; then
  src=sysctl
elif command -v uptime >/dev/null 2>&1; then
  src=uptime
else
  echo "loadavg_read: no load-average source found" >&2
  exit 1
fi

case ${1:-triple} in
  source) printf '%s\n' "$src" ;;
  triple)
    case $src in
      proc) "$parse" </proc/loadavg ;;
      sysctl)
        raw=$(sysctl -n vm.loadavg)
        printf 'load averages: %s\n' "$raw" | tr -d '{}' | "$parse"
        ;;
      uptime)
        out=$(uptime)
        printf '%s\n' "$out" | "$parse"
        ;;
      *)
        echo "loadavg_read: internal error: source $src" >&2
        exit 1
        ;;
    esac
    ;;
  *)
    echo "usage: loadavg_read.sh [triple|source]" >&2
    exit 2
    ;;
esac
