#!/bin/sh
# tree.sh MODE DIR HOLD: build a small process tree under the signal setup MODE names.
# DIR is a scratch directory; HOLD is the compiled hold probe (see hold.c).
# Every mode first records its own pid in DIR/shell.pid, so a test can signal exactly this shell.
#
#   naive     background hold, then wait: no trap, nothing forwards a signal
#   forward   trap TERM and forward it to the background hold; wait until it is gone
#   exec      replace the shell with hold: one process, no wrapper to leave a child behind
#   fgtrap    trap TERM, run hold in the foreground: when does the trap run?
#   waittrap  trap TERM, run hold in the background and wait: when does the trap run?
#   forktrap  as waittrap, but the trap runs an external command and hold lasts 3 seconds
#   pipeline  an asynchronous two-stage pipeline: which process does $! name?
#   group     three background holds, one of them under a subshell
#   async     background hold: which dispositions does it inherit?
#   fg        foreground hold: which dispositions does it inherit?
#   ign       trap '' TERM, then a foreground hold
#   handler   trap ':' TERM, then a foreground hold
#   leave     background hold, then exit without waiting
#   status    background hold, kill it with TERM, print the status wait reports
set -u
mode=$1
dir=$2
hold=$3

printf '%s\n' "$$" >"$dir/shell.pid"

# report NAME: write "alive" or "dead" to DIR/trap.state, by whether hold NAME is still running.
# Built-ins only: a trap that forks changes how zsh's wait ends (see forktrap).
report() {
  read -r first <"$dir/$1.info"
  first=${first%% *}
  pid=${first#pid=}
  if kill -0 "$pid" 2>/dev/null; then
    state=alive
  else
    state=dead
  fi
  printf '%s\n' "$state" >"$dir/trap.state"
}

case $mode in
  naive)
    "$hold" "$dir/c" 30 &
    wait
    ;;
  forward)
    child=
    trap 'if [ -n "$child" ]; then kill -TERM "$child"; fi' TERM
    "$hold" "$dir/c" 30 &
    child=$!
    printf '%s\n' "$child" >"$dir/child.pid"
    while kill -0 "$child" 2>/dev/null; do
      wait "$child"
    done
    ;;
  exec)
    exec "$hold" "$dir/c" 30
    ;;
  fgtrap)
    trap 'report c' TERM
    "$hold" "$dir/c" 5
    printf '%s\n' after >"$dir/after"
    ;;
  waittrap)
    trap 'report c' TERM
    "$hold" "$dir/c" 30 &
    child=$!
    wait "$child"
    printf '%s\n' "$?" >"$dir/wait.status"
    kill -KILL "$child"
    wait "$child"
    ;;
  forktrap)
    trap 'report c; cat "$dir/c.info" >/dev/null' TERM
    "$hold" "$dir/c" 3 &
    child=$!
    wait "$child"
    printf '%s\n' "$?" >"$dir/wait.status"
    kill -KILL "$child" 2>/dev/null
    wait "$child" 2>/dev/null
    ;;
  pipeline)
    # shellcheck disable=SC2312 # the pipeline is the probe; its status is never used
    "$hold" "$dir/s1" 30 | "$hold" "$dir/s2" 30 &
    printf '%s\n' "$!" >"$dir/bang.pid"
    wait
    ;;
  group)
    "$hold" "$dir/a" 30 &
    "$hold" "$dir/b" 30 &
    (
      "$hold" "$dir/c" 30
      true
    ) &
    wait
    ;;
  async)
    "$hold" "$dir/c" 30 &
    wait
    ;;
  fg)
    "$hold" "$dir/c" 1
    ;;
  ign)
    trap '' TERM
    "$hold" "$dir/c" 1
    ;;
  handler)
    trap ':' TERM
    "$hold" "$dir/c" 1
    ;;
  leave)
    "$hold" "$dir/c" 30 &
    printf '%s\n' "$!" >"$dir/child.pid"
    # Leave only once the child has recorded its parent, so the exit is the only thing that can reparent it.
    tries=0
    while [ ! -e "$dir/c.info" ] && [ "$tries" -lt 100 ]; do
      sleep 0.1
      tries=$((tries + 1))
    done
    ;;
  status)
    "$hold" "$dir/c" 30 &
    child=$!
    tries=0
    while [ ! -e "$dir/c.info" ] && [ "$tries" -lt 100 ]; do
      sleep 0.1
      tries=$((tries + 1))
    done
    {
      kill -TERM "$child"
      wait "$child"
      rc=$?
    } 2>/dev/null
    # Not "status": zsh has a read-only special parameter of that name, and assigning it is fatal.
    printf 'status=%s\n' "$rc"
    ;;
  *)
    printf 'tree.sh: unknown mode %s\n' "$mode" >&2
    exit 2
    ;;
esac
