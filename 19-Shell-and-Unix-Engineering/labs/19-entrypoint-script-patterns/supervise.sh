#!/bin/sh
# supervise.sh CMD [ARG...]: run CMD as a child, forward TERM and INT to it, exit with its status.
# Use this shape only when the shell must outlive the service (cleanup, several processes);
# otherwise exec. A signal that arrives before the child exists is remembered and replayed.
set -u
child=
pending=

# shellcheck disable=SC2329 # invoked from the trap strings below
forward() {
  if [ -n "$child" ]; then
    kill -s "$1" "$child" 2>/dev/null || :
  else
    pending=$1
  fi
}

trap 'forward TERM' TERM
trap 'forward INT' INT

"$@" &
child=$!
if [ -n "$pending" ]; then
  kill -s "$pending" "$child" 2>/dev/null || :
fi

# wait returns early with a status above 128 when a trapped signal arrives, and the child may
# still be running; a second wait on a reaped pid is 127, so loop on liveness instead.
rc=0
while :; do
  if wait "$child"; then rc=0; else rc=$?; fi
  kill -0 "$child" 2>/dev/null || break
done
trap - TERM INT
exit "$rc"
