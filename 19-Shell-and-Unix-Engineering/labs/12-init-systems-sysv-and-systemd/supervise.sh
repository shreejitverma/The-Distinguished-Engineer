#!/bin/sh
# supervise.sh PIDFILE CMD [ARG...]
#
# The smallest shell supervisor: start CMD in the background, record its PID in PIDFILE, wait
# for it, and print "status=N", the status the shell's wait builtin returned.
# Shells disagree on how a signal death is reported (128+N, 256+N or 384+N).

# Native zsh neither splits unquoted expansions nor tolerates an unmatched glob; sh mode fixes both.
if [ -n "${ZSH_VERSION-}" ]; then
  emulate -R sh
fi

pidfile=${1-}
if [ -z "$pidfile" ] || [ "$#" -lt 2 ]; then
  echo "Usage: $0 PIDFILE CMD [ARG...]" >&2
  exit 1
fi
shift

"$@" &
child=$!
echo "$child" >"$pidfile"
wait "$child"
echo "status=$?"
