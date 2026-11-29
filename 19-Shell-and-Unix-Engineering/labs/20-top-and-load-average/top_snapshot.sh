#!/bin/sh
# top_snapshot: run this host's top for two samples in batch mode and report from the last frame.
# Usage: top_snapshot.sh [triple|frames]
#   triple   print the load averages in the last frame as "L1 L5 L15" (default)
#   frames   print how many frames the run produced (2 where -b -n 2 or -l 2 is honoured)
# Tries the procps and BusyBox form (top -b -n 2 -d 1) first, then the macOS form (top -l 2 -s 1).
# Example: top_snapshot.sh  ->  0.52 0.58 0.59
set -eu

here=$(dirname "$0")
export LC_ALL=C COLUMNS=200

case ${1:-triple} in
  triple | frames) what=${1:-triple} ;;
  *)
    echo "usage: top_snapshot.sh [triple|frames]" >&2
    exit 2
    ;;
esac

if out=$(top -b -n 2 -d 1 2>/dev/null </dev/null); then
  :
elif out=$(top -l 2 -s 1 -n 0 2>/dev/null </dev/null); then
  :
else
  echo "top_snapshot: this top accepts neither -b -n 2 -d 1 nor -l 2 -s 1" >&2
  exit 1
fi

case $what in
  frames) printf '%s\n' "$out" | "$here/top_last_frame.sh" count ;;
  triple) printf '%s\n' "$out" | "$here/top_last_frame.sh" last | "$here/loadavg_parse.sh" ;;
  *) exit 2 ;;
esac
