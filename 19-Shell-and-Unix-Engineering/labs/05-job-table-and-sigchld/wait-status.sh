#!/bin/sh
# Probes for what the wait utility returns and which child statuses a shell remembers.
# Usage: wait-status.sh MODE
# Every child is an external /bin/sh or /bin/sleep, so a fork and an exec really happen.
# Diagnostics go to /dev/null; each probe prints key=value lines on standard output only.
exec 2>/dev/null

mode=${1:?usage: wait-status.sh MODE}

case $mode in
  exit)
    /bin/sh -c 'exit 7' &
    wait "$!"
    echo "status=$?"
    ;;
  pipeline)
    # The status of an asynchronous pipeline is the status of its last stage.
    /bin/sh -c 'exit 1' | /bin/sh -c 'exit 2' &
    wait "$!"
    echo "status=$?"
    ;;
  signal)
    # The child kills itself with SIGTERM; the encoding of that status is shell specific.
    # shellcheck disable=SC2016 # $$ must reach the child shell unexpanded
    /bin/sh -c 'kill -TERM $$' &
    wait "$!"
    echo "status=$?"
    ;;
  unknown)
    wait 999999
    echo "status=$?"
    ;;
  subshell)
    # A subshell does not know the parent's children (POSIX.1-2024 XCU 2.13).
    /bin/sleep 1 &
    p=$!
    (
      wait "$p"
      echo "in-subshell=$?"
    )
    wait "$p"
    echo "in-parent=$?"
    ;;
  twice)
    # POSIX says a pid that has been waited for is no longer known.
    /bin/sh -c 'exit 7' &
    p=$!
    wait "$p"
    echo "first=$?"
    wait "$p"
    echo "second=$?"
    ;;
  unwaited)
    # $! was referenced for each job, so all three statuses must be kept and be retrievable
    # in any order, even though all three children have exited before the first wait.
    /bin/sh -c 'exit 3' &
    a=$!
    /bin/sh -c 'exit 4' &
    b=$!
    /bin/sh -c 'exit 5' &
    c=$!
    /bin/sleep 1
    wait "$c"
    echo "c=$?"
    wait "$a"
    echo "a=$?"
    wait "$b"
    echo "b=$?"
    ;;
  bare-forget)
    # q exits at once and is not the job $! names when the bare wait runs.
    /bin/sh -c 'exit 5' &
    q=$!
    /bin/sleep 2 &
    /bin/sleep 1
    wait
    echo "bare=$?"
    wait "$q"
    echo "after=$?"
    ;;
  bare-last)
    # l is the job $! names when the bare wait runs.
    /bin/sh -c 'exit 6' &
    l=$!
    /bin/sleep 1
    wait
    echo "bare=$?"
    wait "$l"
    echo "after=$?"
    ;;
  *)
    echo "wait-status.sh: unknown mode: $mode"
    exit 64
    ;;
esac
