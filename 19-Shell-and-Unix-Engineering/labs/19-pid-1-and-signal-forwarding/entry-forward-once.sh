#!/bin/sh
# Buggy forwarder: the same traps, but one wait.
# The trapped signal ends that wait early, so the wrapper exits while the child is still shutting down.
# Usage: entry-forward-once.sh TARGET LOG [LINGER_SECS]
child=
# shellcheck disable=SC2329 # invoked from the trap strings below
forward() {
  if [ -n "$child" ]; then
    kill -s "$1" "$child" 2>/dev/null
  fi
}
trap 'forward TERM' TERM
trap 'forward HUP' HUP
"$1" serve "$2" "${3:-0}" &
child=$!
wait "$child"
exit "$?"
