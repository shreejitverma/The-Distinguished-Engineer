#!/bin/sh
# exit_status_map.sh: how the shell under test turns process outcomes into $?, and what it says about limits.
#
# usage: exit_status_map.sh MODE [ARG...]
#   exit N                  run (exit N) in a subshell and print $?, so the shell's own status folding shows
#   signal NAME             kill a background /bin/sleep with NAME and print the status wait reports
#   ambiguity PROBE         print $? after PROBE dies of SIGTERM and after PROBE calls _exit(143)
#   path-status PATH        run PATH as a command (stderr hidden) and print $?
#   e2big SIZE              hold SIZE bytes in a variable, exec /usr/bin/env with it as one argument, print $?
#   ulimit-n                print the soft and hard open-file limit the ulimit builtin reports
#   kill0                   print the status of kill -0 for this shell and for a reaped child

set -u

# Wait until the background child has replaced the forked shell with /bin/sleep: a signal sent
# between fork and exec can be swallowed by shells that catch SIGTERM (mksh), and the status of
# a child killed in that window is not the status of a killed /bin/sleep.
wait_for_exec() {
  pid=$1
  tries=0
  while [ "$tries" -lt 100 ]; do
    comm=
    if [ -r "/proc/$pid/comm" ]; then
      read -r comm <"/proc/$pid/comm" || comm=
    else
      comm=$(ps -o comm= -p "$pid" 2>/dev/null) || comm=
    fi
    case $comm in
      *sleep*) return 0 ;;
      *) ;;
    esac
    tries=$((tries + 1))
    sleep 0.1 2>/dev/null || /bin/sleep 1
  done
  return 1
}

mode=${1:-}
case $mode in
  exit)
    (exit "${2:?missing status}")
    echo "$?"
    ;;
  signal)
    /bin/sleep 30 &
    child=$!
    if ! wait_for_exec "$child"; then
      echo "child never exec'd" >&2
      exit 3
    fi
    kill -s "${2:?missing signal name}" "$child"
    # The group redirection hides the job notice that bash 3.2 prints for a killed background job.
    {
      wait "$child"
      st=$?
    } 2>/dev/null
    echo "$st"
    ;;
  ambiguity)
    probe=${2:?missing probe path}
    # The group redirection hides the "Terminated" notice bash prints for a foreground child killed by a signal.
    {
      "$probe" selfkill TERM
      by_signal=$?
    } 2>/dev/null
    "$probe" exit 143
    by_exit=$?
    echo "signal=$by_signal exit=$by_exit"
    ;;
  path-status)
    "${2:?missing path}" 2>/dev/null
    echo "$?"
    ;;
  e2big)
    size=${2:?missing size}
    payload=$(head -c "$size" /dev/zero | tr '\0' a)
    echo "held=${#payload}"
    /usr/bin/env true "$payload" 2>/dev/null
    echo "status=$?"
    ;;
  ulimit-n)
    if command -v ulimit >/dev/null 2>&1; then
      # shellcheck disable=SC3045 # POSIX.1-2024 ulimit defines -H and -S; ShellCheck predates it
      soft=$(ulimit -Sn)
      # shellcheck disable=SC3045 # same reason
      hard=$(ulimit -Hn)
      echo "$soft $hard"
    else
      echo "ulimit=absent"
    fi
    ;;
  kill0)
    kill -0 "$$" 2>/dev/null
    self=$?
    /bin/sleep 0 &
    child=$!
    wait "$child"
    kill -0 "$child" 2>/dev/null
    gone=$?
    if [ "$gone" -ne 0 ]; then
      gone=nonzero
    fi
    echo "self=$self gone=$gone"
    ;;
  *)
    echo "usage: exit_status_map.sh MODE [ARG...]" >&2
    exit 2
    ;;
esac
