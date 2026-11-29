#!/bin/sh
# Correct forwarding wrapper: trap, background the child, wait in a loop, exit with its status.
# Usage: entry-forward.sh TARGET LOG [LINGER_SECS]
child=
# shellcheck disable=SC2329 # invoked from the trap strings below
forward() {
  if [ -n "$child" ]; then
    kill -s "$1" "$child" 2>/dev/null
  fi
}
trap 'forward TERM' TERM
trap 'forward HUP' HUP
trap 'forward USR1' USR1
"$1" serve "$2" "${3:-0}" &
child=$!
while :; do
  wait "$child"
  status=$?
  # A trapped signal ends wait early with a status above 128 while the child still runs: wait again.
  if ! kill -0 "$child" 2>/dev/null; then
    break
  fi
done
exit "$status"
