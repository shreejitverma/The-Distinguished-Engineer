#!/bin/sh
# wait_probe.sh MODE VICTIM DIR: print what `wait` reports for one situation, as key=value lines.
# Every value is computed in this shell; VICTIM is the exec'd helper from bgvictim.c.
#   status    wait PID, bare wait, the status of `&` itself, several operands, a PID that is not a child
#   operands  wait P2 P1 where P2 fails early and P1 is still running: does wait go on to P1
#   reuse     wait PID twice for the same finished child
#   forget    wait PID after bare `wait`, for an already finished child and one still running
#   subshell  wait inside `( )`: does it block, and what does it report
#   jobspec   wait %% on running jobs with job control off
#   jobnum    wait %1 for the first job started inside a `case` arm (zsh numbers it 2)
#   jobspec_late  wait PID for a finished child, then try %% on a different finished child
#   pipeline  wait on "$!" of an asynchronous pipeline
#   trap      a trapped signal makes wait return at once, with the child still running
#   signal    the status wait reports for a child killed by SIGTERM and by SIGKILL
#   exit      a shell that ends right after `&` does not wait for the job
#   cmdsub_held   `$(cmd & echo hi)`: the background child still holds the capture pipe open
#   cmdsub_quiet  the same with the child's output redirected away
mode=$1
victim=$2
dir=$3

# await_file FILE: poll up to 10 s for FILE; the helper writes it once it is exec'd and running.
await_file() {
  n=0
  while [ ! -e "$1" ]; do
    n=$((n + 1))
    if [ "$n" -gt 100 ]; then
      printf 'wait_probe.sh: timed out waiting for %s\n' "$1" >&2
      return 1
    fi
    /bin/sleep 0.1
  done
}

# alive PID: print yes or no for whether PID still exists.
alive() {
  if kill -0 "$1" 2>/dev/null; then
    echo yes
  else
    echo no
  fi
}

show_capture() {
  printf 'captured=%s\n' "$captured"
  if [ -e "$dir/done" ]; then
    printf 'done_at_return=yes\n'
  else
    printf 'done_at_return=no\n'
  fi
}

case $mode in
  status)
    "$victim" exit 7 &
    wait "$!"
    printf 'wait_pid=%s\n' "$?"
    "$victim" exit 3 &
    wait
    printf 'wait_all=%s\n' "$?"
    "$victim" exit 9 &
    printf 'async_list=%s\n' "$?"
    wait
    "$victim" exit 3 &
    p1=$!
    "$victim" exit 0 &
    p2=$!
    /bin/sleep 1
    wait "$p2" "$p1"
    printf 'last_operand=%s\n' "$?"
    wait "$$" 2>/dev/null
    printf 'not_a_child=%s\n' "$?"
    ;;
  operands)
    # The first operand fails after 1 s; the last one is still running and would exit 0 after 3 s.
    "$victim" after 1 5 &
    p2=$!
    "$victim" after 3 0 &
    p1=$!
    wait "$p2" "$p1"
    printf 'status=%s\n' "$?"
    last_alive=$(alive "$p1")
    printf 'last_alive=%s\n' "$last_alive"
    wait "$p1" 2>/dev/null
    ;;
  reuse)
    "$victim" exit 42 &
    p=$!
    wait "$p"
    printf 'first=%s\n' "$?"
    wait "$p" 2>/dev/null
    printf 'second=%s\n' "$?"
    ;;
  forget)
    "$victim" exit 6 &
    done_pid=$!
    /bin/sleep 2
    "$victim" after 3 5 &
    p=$!
    if kill -0 "$p" 2>/dev/null; then
      printf 'live_at_entry=yes\n'
    else
      printf 'live_at_entry=no\n'
    fi
    wait
    printf 'bare=%s\n' "$?"
    if kill -0 "$p" 2>/dev/null; then
      printf 'live_at_return=yes\n'
    else
      printf 'live_at_return=no\n'
    fi
    wait "$p" 2>/dev/null
    printf 'running_after_bare=%s\n' "$?"
    wait "$done_pid" 2>/dev/null
    printf 'done_after_bare=%s\n' "$?"
    ;;
  subshell)
    "$victim" after 3 0 &
    p=$!
    (wait "$p" 2>/dev/null)
    printf 'sub_pid=%s\n' "$?"
    alive_after_pid=$(alive "$p")
    printf 'alive_after_pid=%s\n' "$alive_after_pid"
    (wait)
    printf 'sub_all=%s\n' "$?"
    alive_after_bare=$(alive "$p")
    printf 'alive_after_bare=%s\n' "$alive_after_bare"
    wait "$p" 2>/dev/null
    ;;
  jobspec)
    "$victim" after 1 4 &
    wait %% 2>/dev/null
    printf 'first=%s\n' "$?"
    "$victim" after 1 6 &
    wait %% 2>/dev/null
    printf 'second=%s\n' "$?"
    ;;
  jobnum)
    "$victim" after 1 4 &
    wait %1 2>/dev/null
    printf 'percent1=%s\n' "$?"
    wait
    ;;
  jobspec_late)
    "$victim" exit 4 &
    pa=$!
    /bin/sleep 2
    wait "$pa" 2>/dev/null
    printf 'pid_after_exit=%s\n' "$?"
    "$victim" exit 6 &
    /bin/sleep 2
    wait %% 2>/dev/null
    printf 'spec_after_exit=%s\n' "$?"
    ;;
  pipeline)
    # shellcheck disable=SC2312 # the first stage's status is hidden on purpose: $! is the last stage
    "$victim" exit 3 | "$victim" pid "$dir/last-pid" 4 &
    p=$!
    wait "$p"
    printf 'last_stage=%s\n' "$?"
    IFS= read -r last_pid <"$dir/last-pid" || exit 1
    printf 'async_pid=%s\nlast_pid=%s\n' "$p" "$last_pid"
    ;;
  trap)
    ran=no
    trap 'ran=yes' TERM
    "$victim" hold "$dir/ready" &
    p=$!
    if ! await_file "$dir/ready"; then
      kill -KILL "$p" 2>/dev/null
      wait "$p" 2>/dev/null
      exit 1
    fi
    me=$$
    # The sender lingers after its kill so that its exit cannot land in the same wake-up (zsh).
    (
      /bin/sleep 1
      kill -TERM "$me"
      /bin/sleep 1
    ) &
    sender=$!
    wait "$p"
    rc=$?
    printf 'rc=%s\n' "$rc"
    printf 'trap=%s\n' "$ran"
    child_alive=$(alive "$p")
    printf 'child_alive=%s\n' "$child_alive"
    {
      kill "$p"
      wait "$p"
      wait "$sender"
    } 2>/dev/null
    ;;
  signal)
    "$victim" hold "$dir/ready1" &
    p=$!
    if ! await_file "$dir/ready1"; then
      kill -KILL "$p" 2>/dev/null
      wait "$p" 2>/dev/null
      exit 1
    fi
    kill -TERM "$p" || exit 1
    {
      wait "$p"
    } 2>/dev/null
    printf 'term=%s\n' "$?"
    "$victim" hold "$dir/ready2" &
    p=$!
    if ! await_file "$dir/ready2"; then
      kill -KILL "$p" 2>/dev/null
      wait "$p" 2>/dev/null
      exit 1
    fi
    kill -KILL "$p" || exit 1
    {
      wait "$p"
    } 2>/dev/null
    printf 'kill=%s\n' "$?"
    ;;
  exit)
    # Silence the child's descriptors: a harness that reads this script's output pipe would otherwise
    # not see it close until the child exits. The shell's own descriptors are redirected, not the async
    # command's: yash runs an async command that has a redirection in an extra subshell, and that
    # subshell keeps the original descriptors, so the pipe would stay open anyway (see cmdsub_quiet).
    printf 'launched\n'
    exec >/dev/null 2>&1
    "$victim" touch 2 "$dir/done" &
    ;;
  cmdsub_held)
    captured=$(
      "$victim" touch 3 "$dir/done" &
      echo hi
    )
    show_capture
    ;;
  cmdsub_quiet)
    captured=$(
      "$victim" touch 3 "$dir/done" >/dev/null 2>&1 &
      echo hi
    )
    show_capture
    ;;
  *)
    printf 'wait_probe.sh: unknown mode %s\n' "$mode" >&2
    exit 2
    ;;
esac
# Cleanup commands above end with the status of a killed child; the probe itself succeeded.
exit 0
