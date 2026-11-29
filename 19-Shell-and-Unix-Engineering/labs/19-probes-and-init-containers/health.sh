#!/bin/sh
# health: an exec-probe script that separates liveness from readiness.
# Usage: health.sh live|ready STATE_DIR
# The application writes three files in STATE_DIR:
#   counter  a heartbeat the application increments (any text that changes)
#   ready    a marker that exists once the application finished warming up
#   dep      the text "ok" while its dependency is reachable
# live requires a heartbeat that advances between probes; it never reads dep.
# ready needs the marker and dep to be ok.
# Exit status drives the probe result; the text is for the event message.
set -u

probe_live() {
  now=''
  if [ ! -r "$dir/counter" ]; then
    echo "no heartbeat counter"
    return 1
  fi
  # read returns non-zero on a last line without a newline but still fills the variable
  IFS= read -r now <"$dir/counter"
  if [ -z "$now" ]; then
    echo "empty heartbeat counter"
    return 1
  fi
  before=''
  if [ -f "$dir/seen" ] && [ -r "$dir/seen" ]; then
    IFS= read -r before <"$dir/seen"
  fi
  if ! { printf '%s\n' "$now" >"$dir/seen"; } 2>/dev/null; then
    echo "cannot record heartbeat"
    return 1
  fi
  if [ "$now" = "$before" ]; then
    echo "heartbeat stalled at $now"
    return 1
  fi
  echo "heartbeat $now"
}

probe_ready() {
  if [ ! -e "$dir/ready" ]; then
    echo "not marked ready"
    return 1
  fi
  dep=''
  if [ -r "$dir/dep" ]; then
    IFS= read -r dep <"$dir/dep"
  fi
  if [ "$dep" != ok ]; then
    echo "dependency not ok: ${dep:-unknown}"
    return 1
  fi
  echo "ready"
}

if [ "$#" -ne 2 ]; then
  echo "usage: health.sh live|ready STATE_DIR" >&2
  exit 2
fi
dir=$2
case $1 in
  live) probe_live ;;
  ready) probe_ready ;;
  *)
    echo "health: unknown probe: $1" >&2
    exit 2
    ;;
esac
