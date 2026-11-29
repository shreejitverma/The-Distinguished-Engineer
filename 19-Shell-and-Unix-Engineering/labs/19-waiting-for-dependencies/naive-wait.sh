#!/bin/sh
# naive-wait.sh MARKER SECONDS - the anti-pattern: a trap plus a foreground sleep.
# MARKER is created once the trap is installed and the first sleep is about to start.
trap 'echo terminated; exit 143' TERM
: >"$1"
while :; do
  /bin/sleep "$2"
done
