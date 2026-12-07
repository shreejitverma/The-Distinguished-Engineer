#!/bin/sh
# Correct forwarding wrapper: trap, background the child, wait in a loop, exit with its status.
# Usage: entry-forward.sh TARGET LOG [LINGER_SECS]
child=
trapped=0
# shellcheck disable=SC2329 # invoked from the trap strings below
forward() {
  trapped=1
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
  trapped=0
  wait "$child"
  rc=$?
  # No trap ran, so wait returned the child's own status.
  [ "$trapped" -eq 1 ] || break
  # A trap ran. A child that still exists (even as a zombie) means wait was interrupted: wait again.
  if kill -0 "$child" 2>/dev/null; then
    continue
  fi
  # The child is gone and the shell has reaped it. If no wait has reported it yet, this one returns its
  # status at once; if the last wait already did (zsh can run the trap and still collect the child),
  # the PID is no longer known and wait returns 127, so the status in hand is the child's.
  wait "$child" 2>/dev/null
  last=$?
  if [ "$last" -ge 0 ] && [ "$last" -ne 127 ]; then
    rc=$last
  fi
  break
done
exit "$rc"
