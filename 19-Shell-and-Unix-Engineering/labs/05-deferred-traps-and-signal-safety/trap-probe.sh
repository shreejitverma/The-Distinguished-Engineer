#!/bin/sh
# trap-probe.sh MODE: show when a shell runs the action of a trapped signal.
# The probe signals itself from a background sender, so every timing has a
# one-second margin: the signal arrives at t=1 and the foreground work ends later.
# PROBE_DIR must name an existing scratch directory (the bats test passes its own).
#
# Modes:
#   foreground  trap action runs only after the foreground command has been reaped
#   foreground-async  zsh with TRAPS_ASYNC: the action runs while the child is still alive
#   wait        wait returns early with status > 128, then the trap runs
#   wait-loop   retry wait while the child lives to recover its real exit status
#   status      $? after the trap action is the value from before it
#   coalesce    three deliveries between two safe points run the action how often
#   read        a trapped signal while read blocks on a FIFO: restart, or return early
#   read-posix  the same under bash set -o posix
#   loop        a loop made only of builtins still reaches a safe point
#   nested      a second signal during a trap action runs at the next safe point
#   default      control: with no trap the default action ends the shell at once

mode=${1:?usage: trap-probe.sh MODE}
dir=${PROBE_DIR:?PROBE_DIR is not set}
me=$$

# send_after SECONDS SIGNAL...: after SECONDS, signal the shell once per name, a second apart.
# The sender lingers for a second after the last signal so its exit cannot coincide with it.
send_after() {
  delay=$1
  shift
  (
    /bin/sleep "$delay"
    for sig in "$@"; do
      kill -s "$sig" "$me"
      /bin/sleep 1
    done
  ) >/dev/null 2>&1 &
}

case $mode in
  foreground | foreground-async)
    if [ "$mode" = foreground-async ]; then
      # zsh only: TRAPS_ASYNC runs the action as soon as the signal arrives, even mid-wait.
      [ -n "${ZSH_VERSION-}" ] || {
        echo "foreground-async needs zsh" >&2
        exit 3
      }
      setopt TRAPS_ASYNC
    fi
    # shellcheck disable=SC2016 # the action is evaluated when the trap fires
    trap 'if kill -0 "$(cat "$PROBE_DIR/child.pid")" 2>/dev/null; then echo "trap: child alive"; else echo "trap: child reaped"; fi' USR1
    send_after 1 USR1
    /bin/sh -c 'echo $$ >"$1"; exec /bin/sleep 3' sh "$dir/child.pid"
    echo "foreground: returned"
    ;;
  wait)
    trap 'echo "trap: ran"' USR1
    /bin/sleep 3 &
    child=$!
    send_after 1 USR1
    wait "$child"
    st=$?
    above=no
    [ "$st" -gt 128 ] && above=yes
    echo "wait: status>128 is $above ($st)"
    if kill -0 "$child" 2>/dev/null; then echo "wait: child still running"; else echo "wait: child gone"; fi
    ;;
  wait-loop)
    # An interrupted wait returns early with the child still running; looping on kill -0
    # recovers the child's real exit status (5 here), including in ksh93.
    trap 'echo "trap: ran"' USR1
    /bin/sh -c '/bin/sleep 3; exit 5' &
    child=$!
    send_after 1 USR1
    rounds=0
    while :; do
      wait "$child"
      st=$?
      rounds=$((rounds + 1))
      kill -0 "$child" 2>/dev/null || break
    done
    echo "wait-loop: status=$st rounds=$rounds"
    ;;
  status)
    trap '(exit 3)' USR1
    send_after 1 USR1
    /bin/sh -c '/bin/sleep 3; exit 7'
    # shellcheck disable=SC2016 # the expansion belongs to the shell under test
    echo "after trap: status=$?"
    ;;
  coalesce)
    n=0
    # shellcheck disable=SC2016 # the action is evaluated when the trap fires
    trap 'n=$((n + 1))' USR1
    send_after 1 USR1 USR1 USR1
    /bin/sleep 5
    echo "deliveries=3 runs=$n"
    ;;
  loop)
    stop=0
    trap 'stop=1' USR1
    send_after 1 USR1
    # shellcheck disable=SC2016 # the expansion belongs to the shell under test
    while [ "$stop" = 0 ]; do :; done
    echo "loop: left after the trap"
    ;;
  nested)
    # USR1 lands at t=1 in the main sleep, whose end at t=2 runs the USR1 action; USR2 lands at
    # t=3, in the middle of the action's own sleep (t=2 to t=4), a second from either boundary.
    # Sending USR2 at t=2 instead would race the end of the main sleep and leave both pending.
    trap 'echo "usr1: begin"; /bin/sleep 2; echo "usr1: end"' USR1
    trap 'echo "usr2: ran"' USR2
    send_after 1 USR1
    send_after 3 USR2
    /bin/sleep 2
    echo "main: returned"
    ;;
  read | read-posix)
    if [ "$mode" = read-posix ]; then
      # bash only: POSIX mode makes read interruptible by a trapped signal (bash 4.3 NEWS).
      [ -n "${BASH_VERSION-}" ] || {
        echo "read-posix needs bash" >&2
        exit 3
      }
      # shellcheck disable=SC3040 # bash-only option, guarded by BASH_VERSION above
      set -o posix
    fi
    # The writer opens the FIFO first and sends its line at t=3, so the reader blocks in read(2).
    mkfifo "$dir/fifo"
    (
      exec 4>"$dir/fifo"
      /bin/sleep 3
      echo late >&4
    ) >/dev/null 2>&1 &
    trap 'echo "trap: ran"' USR1
    send_after 1 USR1
    line=
    read -r line <"$dir/fifo"
    st=$?
    echo "read: status=$st line=<$line>"
    ;;
  default)
    send_after 1 USR1
    /bin/sleep 3
    echo "unreachable"
    ;;
  *)
    echo "unknown mode: $mode" >&2
    exit 2
    ;;
esac
