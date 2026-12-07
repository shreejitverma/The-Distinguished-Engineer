#!/bin/sh
# The anti-pattern the Debian Policy warns about: set -e, no idempotence, no status.
# Usage: naive-initscript.sh {start|stop|status}; needs SVC_RUNDIR.
set -e
pidfile=$SVC_RUNDIR/naive.pid
case $1 in
  start)
    (exec /bin/sleep 300 >/dev/null 2>&1 3>&-) &
    echo $! >"$pidfile"
    ;;
  stop)
    pid=$(cat "$pidfile")
    kill "$pid"
    rm -f "$pidfile"
    ;;
  status)
    pid=$(cat "$pidfile")
    kill -0 "$pid"
    ;;
  *) ;;
esac
