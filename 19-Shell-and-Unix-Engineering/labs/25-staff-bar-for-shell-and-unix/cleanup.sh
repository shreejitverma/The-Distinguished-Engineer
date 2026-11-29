#!/bin/sh
# cleanup.sh MODE WORKDIR: a script with a TERM trap that records whether its child was still alive.
#   foreground  the child runs in the foreground, so POSIX.1-2024 XCU 2.12 defers the trap until it exits.
#   wait        the child runs in the background and the script blocks in `wait`, which returns at once.
# Usage: cleanup.sh foreground|wait WORKDIR     (drive.sh sends the TERM)
mode=${1-} work=${2-}
on_term() {
  child=$(cat "$work/child.pid")
  if kill -0 "$child" 2>/dev/null; then
    echo child-alive >"$work/log"
  else
    echo child-gone >"$work/log"
  fi
  exit 143
}
trap on_term TERM
case $mode in
  foreground)
    # shellcheck disable=SC2016 # the expansions belong to the child shell
    sh -c 'echo $$ >"$1/child.pid"; exec /bin/sleep 2' sh "$work"
    ;;
  wait)
    /bin/sleep 30 &
    echo "$!" >"$work/child.pid"
    wait
    ;;
  *)
    echo "usage: cleanup.sh foreground|wait WORKDIR" >&2
    exit 2
    ;;
esac
