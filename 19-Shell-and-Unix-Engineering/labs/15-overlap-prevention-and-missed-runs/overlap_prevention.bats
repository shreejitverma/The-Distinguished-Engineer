#!/usr/bin/env bats
# Lab for "Overlap Prevention and Missed Runs": atomic locking, kernel lock semantics, queue and drop policies, coalescing, and the anacron day-delta rule.

setup() {
  load ../lib/lab
  LAB=$BATS_TEST_DIRNAME
  FD_LOCK=$BATS_TEST_TMPDIR/fd_lock
  "${CC:-cc}" -Wall -Wextra -Werror -o "$FD_LOCK" "$LAB/fd_lock.c"
  [ -x "$FD_LOCK" ]
  export FD_LOCK
}

teardown() {
  # Kill any lingering background jobs started during failed tests
  # shellcheck disable=SC2086,SC2248 # the variable holds a space-separated pid list
  [ -z "${TEST_BG_PIDS-}" ] || kill -9 $TEST_BG_PIDS 2>/dev/null || true
}

@test "mkdir lock prevents concurrent overlap and releases on normal exit" {
  lockdir="$BATS_TEST_TMPDIR/test_mkdir.d"

  # Start background process holding lock for 2 seconds
  run_lab "$LAB/overlap_guard.sh" mkdir "$lockdir" /bin/sleep 2 &
  bg_pid=$!
  TEST_BG_PIDS="$bg_pid"

  # Wait for lock to be established
  lab_poll 2 test -d "$lockdir"

  # Concurrent invocation must fail immediately with status 75
  run_lab "$LAB/overlap_guard.sh" mkdir "$lockdir" /bin/echo "concurrent"
  [ "$status" -eq 75 ]
  [ "$output" = "LOCKED" ]

  # Wait for background job to finish
  wait "$bg_pid"

  # Lock directory must have been removed by trap
  [ ! -d "$lockdir" ]

  # Next invocation must succeed
  run_lab "$LAB/overlap_guard.sh" mkdir "$lockdir" /bin/echo "acquired"
  [ "$status" -eq 0 ]
  [ "$output" = "acquired" ]
}

@test "noclobber lock prevents concurrent overlap and releases on normal exit" {
  lockfile="$BATS_TEST_TMPDIR/test_noclobber.lock"

  # Start background process holding lock
  run_lab "$LAB/overlap_guard.sh" noclobber "$lockfile" /bin/sleep 2 &
  bg_pid=$!
  TEST_BG_PIDS="$bg_pid"

  # Wait for lockfile to appear
  lab_poll 2 test -f "$lockfile"

  # Concurrent invocation must fail with status 75
  run_lab "$LAB/overlap_guard.sh" noclobber "$lockfile" /bin/echo "concurrent"
  [ "$status" -eq 75 ]
  [ "$output" = "LOCKED" ]

  # Wait for background job to finish
  wait "$bg_pid"

  # Lockfile must have been removed by trap
  [ ! -f "$lockfile" ]

  # Next invocation must succeed
  run_lab "$LAB/overlap_guard.sh" noclobber "$lockfile" /bin/echo "acquired"
  [ "$status" -eq 0 ]
  [ "$output" = "acquired" ]
}

@test "a TERM sent to a locked wrapper exits 143 and removes the lock" {
  lab_shell_words
  for kind in mkdir noclobber; do
    lock="$BATS_TEST_TMPDIR/term_$kind.lock"
    "${LAB_SHELL_WORDS[@]}" "$LAB/overlap_guard.sh" "$kind" "$lock" /bin/sleep 3 &
    bg_pid=$!
    TEST_BG_PIDS="$bg_pid"

    # The lock exists, and the wrapped sleep has been running for a second.
    lab_poll 2 test -e "$lock"
    /bin/sleep 1

    kill -TERM "$bg_pid"
    code=0
    wait "$bg_pid" || code=$?

    # POSIX 2.12 runs the trap after the foreground sleep; the trap turns TERM into exit 143.
    # A trap action that merely returned would let the script finish with status 0.
    [ "$code" -eq 143 ]
    [ ! -e "$lock" ]
  done
}

@test "coalescing loop collapses triggers that arrive during a run into one catch-up run" {
  lockdir="$BATS_TEST_TMPDIR/coalesce.d"
  pending="$BATS_TEST_TMPDIR/coalesce.pending"
  counter="$BATS_TEST_TMPDIR/coalesce.count"

  # Start the worker; each pass runs a 2-second job
  run_lab "$LAB/overlap_guard.sh" coalesce "$lockdir" "$pending" "$counter" /bin/sleep 2 &
  bg_pid=$!
  TEST_BG_PIDS="$bg_pid"

  # The counter is written when the first pass starts, so both triggers land inside that pass
  lab_poll 2 test -f "$counter"

  run_lab "$LAB/overlap_guard.sh" coalesce "$lockdir" "$pending" "$counter" /bin/sleep 2
  [ "$status" -eq 0 ]
  [ "$output" = "COALESCED_TRIGGER" ]

  run_lab "$LAB/overlap_guard.sh" coalesce "$lockdir" "$pending" "$counter" /bin/sleep 2
  [ "$status" -eq 0 ]
  [ "$output" = "COALESCED_TRIGGER" ]

  # Wait for the first pass and the single catch-up pass
  wait "$bg_pid"

  # Exactly 2 passes for 3 triggers, no pending flag left, and the lock released
  read -r final_count <"$counter"
  [ "$final_count" -eq 2 ]
  [ ! -e "$pending" ]
  [ ! -d "$lockdir" ]
}

@test "kernel flock prevents overlap and releases automatically on process kill" {
  lockfile="$BATS_TEST_TMPDIR/kernel_flock.lock"

  # Background runner holds flock
  "$FD_LOCK" flock "$lockfile" /bin/sleep 10 &
  bg_pid=$!
  TEST_BG_PIDS="$bg_pid"

  # Short sleep to ensure lock is acquired
  /bin/sleep 1

  # Second runner must fail with BUSY (status 75)
  run "$FD_LOCK" flock "$lockfile" /bin/echo "concurrent"
  [ "$status" -eq 75 ]
  [ "$output" = "BUSY" ]

  # Terminate background runner abruptly (SIGKILL)
  kill -9 "$bg_pid" 2>/dev/null || true
  wait "$bg_pid" 2>/dev/null || true

  # Kernel VFS must have dropped the lock on file table close
  run "$FD_LOCK" flock "$lockfile" /bin/echo "acquired_after_kill"
  [ "$status" -eq 0 ]
  [ "$output" = "acquired_after_kill" ]
}

@test "kernel fcntl record lock excludes a second holder and is released when the holder exits" {
  lockfile="$BATS_TEST_TMPDIR/kernel_fcntl.lock"

  # Background runner holds fcntl lock
  "$FD_LOCK" fcntl "$lockfile" /bin/sleep 2 &
  bg_pid=$!
  TEST_BG_PIDS="$bg_pid"

  # Short sleep to ensure lock is acquired
  /bin/sleep 1

  # Second runner must fail with BUSY
  run "$FD_LOCK" fcntl "$lockfile" /bin/echo "concurrent"
  [ "$status" -eq 75 ]
  [ "$output" = "BUSY" ]

  # Wait for background job to terminate normally
  wait "$bg_pid"

  # Lock is now available
  run "$FD_LOCK" fcntl "$lockfile" /bin/echo "acquired_normal"
  [ "$status" -eq 0 ]
  [ "$output" = "acquired_normal" ]
}

@test "a background child inherits descriptor 9 and keeps the flock after its parent exits" {
  lab_shell_words
  lockfile="$BATS_TEST_TMPDIR/leak.lock"

  # The locked command is the shell under test: it starts a 3-second background sleep and exits.
  # The sleep inherits descriptor 9, which refers to the locked open file description.
  # shellcheck disable=SC2016 # the script belongs to the shell under test
  "$FD_LOCK" flock "$lockfile" "${LAB_SHELL_WORDS[@]}" -c '/bin/sleep 3 </dev/null >/dev/null 2>&1 & exit 0'

  # The parent is gone, yet the lock is still held
  run "$FD_LOCK" flock "$lockfile" /bin/echo "second"
  [ "$status" -eq 75 ]
  [ "$output" = "BUSY" ]

  # The lock frees itself once the leaked sleep exits
  lab_poll 6 "$FD_LOCK" flock "$lockfile" true 2>/dev/null
}

@test "closing descriptor 9 for the background child releases the flock with its parent" {
  lab_shell_words
  lockfile="$BATS_TEST_TMPDIR/noleak.lock"

  # The same script as the leak test, with 9>&- on the background sleep
  # shellcheck disable=SC2016 # the script belongs to the shell under test
  "$FD_LOCK" flock "$lockfile" "${LAB_SHELL_WORDS[@]}" -c '/bin/sleep 5 </dev/null >/dev/null 2>&1 9>&- & exit 0'

  case $(lab_shell_family) in
    yash)
      # yash 2.58.1 runs a background command that has redirections in a child shell, which keeps a
      # saved copy of descriptor 9 (at 100 or above) while the command runs, so the lock stays held.
      run "$FD_LOCK" flock "$lockfile" /bin/echo "second"
      [ "$status" -eq 75 ]
      [ "$output" = "BUSY" ]
      # Closing it with exec inside an explicit subshell leaves no saved copy behind.
      lockfile="$BATS_TEST_TMPDIR/noleak2.lock"
      # shellcheck disable=SC2016 # the script belongs to the shell under test
      "$FD_LOCK" flock "$lockfile" "${LAB_SHELL_WORDS[@]}" -c '(exec 9>&- </dev/null >/dev/null 2>&1; exec /bin/sleep 5) & exit 0'
      lab_poll 3 "$FD_LOCK" flock "$lockfile" true
      ;;
    *)
      # The child closes 9 between fork and exec, which can land just after the parent's exit, so poll;
      # a leaked descriptor would keep the lock for the whole 5 seconds of the sleep.
      lab_poll 3 "$FD_LOCK" flock "$lockfile" true
      ;;
  esac
}

@test "unlinking a flock lock file lets a second holder in while the first still runs" {
  lockfile="$BATS_TEST_TMPDIR/unlink.lock"

  "$FD_LOCK" flock "$lockfile" /bin/sleep 3 &
  bg_pid=$!
  TEST_BG_PIDS="$bg_pid"
  /bin/sleep 1

  # Control: while the path exists the second holder is refused
  run "$FD_LOCK" flock "$lockfile" /bin/echo "second"
  [ "$status" -eq 75 ]
  [ "$output" = "BUSY" ]

  # Remove the path: the next open creates a new inode with its own, free lock
  rm "$lockfile"
  run "$FD_LOCK" flock "$lockfile" /bin/echo "second"
  [ "$status" -eq 0 ]
  [ "$output" = "second" ]

  # The first holder is still running, so two holders overlapped
  kill -0 "$bg_pid"
}

@test "a POSIX record lock is lost when another descriptor of the file closes; flock is not" {
  fcntl_lock="$BATS_TEST_TMPDIR/drop_fcntl.lock"
  flock_lock="$BATS_TEST_TMPDIR/drop_flock.lock"

  # -r opens and closes a second descriptor on the file after locking
  "$FD_LOCK" -r fcntl "$fcntl_lock" /bin/sleep 3 &
  bg_fcntl=$!
  "$FD_LOCK" -r flock "$flock_lock" /bin/sleep 3 &
  bg_flock=$!
  TEST_BG_PIDS="$bg_fcntl $bg_flock"
  /bin/sleep 1

  # The holder is alive but its fcntl lock is gone, so a second holder gets in
  run "$FD_LOCK" fcntl "$fcntl_lock" /bin/echo "second"
  [ "$status" -eq 0 ]
  [ "$output" = "second" ]
  kill -0 "$bg_fcntl"

  # The flock lock belongs to the open file description and survived
  run "$FD_LOCK" flock "$flock_lock" /bin/echo "second"
  [ "$status" -eq 75 ]
  [ "$output" = "BUSY" ]
}

@test "an open file description lock survives closing another descriptor where F_OFD_SETLK exists" {
  lockfile="$BATS_TEST_TMPDIR/ofd.lock"

  run "$FD_LOCK" ofd "$lockfile" true
  case $status in
    0)
      "$FD_LOCK" -r ofd "$lockfile" /bin/sleep 3 &
      bg_pid=$!
      TEST_BG_PIDS="$bg_pid"
      /bin/sleep 1
      run "$FD_LOCK" ofd "$lockfile" /bin/echo "second"
      [ "$status" -eq 75 ]
      [ "$output" = "BUSY" ]
      ;;
    76)
      # Built without F_OFD_SETLK: the helper reports it instead of faking a lock
      [ "$output" = "UNSUPPORTED" ]
      ;;
    *) false ;;
  esac
}

@test "stale PID lockfile detection detects dead process and reclaims lock" {
  lockfile="$BATS_TEST_TMPDIR/stale.lock"

  # Write unreachable PID into lockfile
  printf '9999999\n' >"$lockfile"

  # Script should detect PID 9999999 is dead, remove file, and acquire
  run_lab "$LAB/overlap_guard.sh" stale "$lockfile"
  [ "$status" -eq 0 ]
  [[ "$output" == *"STALE_PID: 9999999"* ]]
  [[ "$output" == *"ACQUIRED:"* ]]
}

@test "stale PID lockfile detection refuses a live holder" {
  lockfile="$BATS_TEST_TMPDIR/live.lock"

  # The bats process is alive and owned by the same user
  printf '%s\n' "$$" >"$lockfile"

  run_lab "$LAB/overlap_guard.sh" stale "$lockfile"
  [ "$status" -eq 75 ]
  [[ "$output" == *"ACTIVE_PID: $$"* ]]
  [ -f "$lockfile" ]
}

@test "queue policy: a blocking waiter runs after the holder, in order, where the drop policy is refused" {
  lab_shell_words
  lockfile="$BATS_TEST_TMPDIR/queue.lock"
  log="$BATS_TEST_TMPDIR/queue.log"

  # The holder logs its start, holds the lock for 2 seconds, then logs its end.
  # shellcheck disable=SC2016 # the script belongs to the shell under test
  "$FD_LOCK" flock "$lockfile" "${LAB_SHELL_WORDS[@]}" -c 'echo first-start >>"$1"; /bin/sleep 2; echo first-end >>"$1"' sh "$log" &
  bg_holder=$!
  TEST_BG_PIDS="$bg_holder"
  lab_poll 2 test -s "$log"

  # Drop policy: the non-blocking attempt is refused at once
  run "$FD_LOCK" flock "$lockfile" /bin/echo "dropped-run"
  [ "$status" -eq 75 ]
  [ "$output" = "BUSY" ]

  # Queue policy: the blocking attempt waits for the holder, then runs
  # shellcheck disable=SC2016 # the script belongs to the shell under test
  "$FD_LOCK" -b flock "$lockfile" "${LAB_SHELL_WORDS[@]}" -c 'echo second >>"$1"' sh "$log"
  wait "$bg_holder"

  # The waiter ran strictly after the holder finished: no overlap and no lost run
  expected=$(printf 'first-start\nfirst-end\nsecond')
  actual=$(cat "$log")
  [ "$actual" = "$expected" ]
}

@test "anacron day-delta rule: skip while delta is in [0, period), run on a negative delta or an unreadable stamp" {
  # The rule from consider_job() in anacron/lock.c: skip when 0 <= today - stamp < period.
  check() {
    run_lab "$LAB/overlap_guard.sh" anacron "$1" "$2" "$3"
    [ "$status" -eq 0 ]
    [ "$output" = "$4" ]
  }
  check 20260101 20260101 1 "SKIP delta=0"
  check 20260101 20260102 1 "RUN delta=1"
  check 20260101 20260107 7 "SKIP delta=6"
  check 20260101 20260108 7 "RUN delta=7"
  # Many missed days still produce a single decision, never a series
  check 20250101 20260101 1 "RUN delta=365"
  # A stamp in the future is clock skew: run again
  check 20260110 20260101 7 "RUN delta=-9"
  # An unreadable stamp counts as never run
  check "" 20260101 7 "RUN delta=none"
  check 2026010 20260101 7 "RUN delta=none"
  # Calendar arithmetic: the leap day, and the months 08 and 09 that break octal arithmetic
  check 20240228 20240301 2 "RUN delta=2"
  check 20240228 20240301 3 "SKIP delta=2"
  check 20230228 20230301 2 "SKIP delta=1"
  check 20230801 20230901 31 "RUN delta=31"
  check 20230801 20230901 32 "SKIP delta=31"
}

@test "a command killed by a signal inside the wrapper still releases the lock" {
  lockdir="$BATS_TEST_TMPDIR/killed.d"
  # shellcheck disable=SC2016 # the script belongs to the shell under test
  run_lab "$LAB/overlap_guard.sh" mkdir "$lockdir" /bin/sh -c 'kill -TERM $$'
  # set -e turns the failed command into the wrapper's own failure, and the EXIT trap still runs
  [ "$status" -ne 0 ]
  [ ! -d "$lockdir" ]
}

@test "the status a shell reports for a foreground command killed by TERM differs between families" {
  # shellcheck disable=SC2016 # the code belongs to the shell under test
  run_lab_c '{ /bin/sh -c "kill -TERM \$\$"; } 2>/dev/null; echo $?'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | posh | mksh) [ "$output" = 143 ] ;;
    ksh93) [ "$output" = 271 ] ;;
    yash) [ "$output" = 399 ] ;;
    *) false ;;
  esac
}

# lock_tool_kind: print util-linux, busybox, or none for the flock command on PATH.
lock_tool_kind() {
  local out
  command -v flock >/dev/null 2>&1 || {
    echo none
    return 0
  }
  out=$(flock --version 2>&1) || true
  case $out in
    *util-linux*) echo util-linux ;;
    *BusyBox* | *busybox*) echo busybox ;;
    *) echo unknown ;;
  esac
}

@test "the platform lock utility refuses a second holder with its own documented conflict status" {
  lab_shell_words
  tested=0
  kind=$(lock_tool_kind)

  if [ "$kind" != none ]; then
    tested=1
    lockfile="$BATS_TEST_TMPDIR/flock_tool.lock"
    flock "$lockfile" /bin/sleep 3 &
    TEST_BG_PIDS="$!"
    /bin/sleep 1
    case $kind in
      util-linux)
        # Conflict status is 1 by default and -E sets it; -w gives up after the timeout
        run flock -n "$lockfile" /bin/echo "second"
        [ "$status" -eq 1 ]
        run flock -n -E 99 "$lockfile" /bin/echo "second"
        [ "$status" -eq 99 ]
        run flock -w 1 -E 98 "$lockfile" /bin/echo "second"
        [ "$status" -eq 98 ]
        ;;
      busybox)
        # BusyBox exits 1 on conflict and has no -E and no -o
        run flock -n "$lockfile" /bin/echo "second"
        [ "$status" -eq 1 ]
        [ -z "$output" ]
        run flock -n -E 99 "$lockfile" /bin/echo "second"
        [ "$status" -ne 0 ]
        [ "$status" -ne 99 ]
        ;;
      *) false ;;
    esac
    wait "$TEST_BG_PIDS"
    TEST_BG_PIDS=""

    # Descriptor leak: with -o util-linux closes the lock descriptor in the command; without it
    # the backgrounded sleep inherits the descriptor and keeps the lock after the shell exits.
    leak="$BATS_TEST_TMPDIR/flock_leak.lock"
    # shellcheck disable=SC2016 # the script belongs to the shell under test
    flock "$leak" "${LAB_SHELL_WORDS[@]}" -c '/bin/sleep 3 </dev/null >/dev/null 2>&1 & exit 0'
    run flock -n "$leak" /bin/echo "second"
    [ "$status" -eq 1 ]
    if [ "$kind" = util-linux ]; then
      noleak="$BATS_TEST_TMPDIR/flock_noleak.lock"
      # shellcheck disable=SC2016 # the script belongs to the shell under test
      flock -o "$noleak" "${LAB_SHELL_WORDS[@]}" -c '/bin/sleep 3 </dev/null >/dev/null 2>&1 & exit 0'
      run flock -n "$noleak" /bin/echo "second"
      [ "$status" -eq 0 ]
      [ "$output" = "second" ]
    fi
    lab_poll 6 flock -n "$leak" true
  fi

  if command -v lockf >/dev/null 2>&1; then
    tested=1
    lockfile="$BATS_TEST_TMPDIR/lockf_tool.lock"
    lockf -k "$lockfile" /bin/sleep 3 &
    TEST_BG_PIDS="$!"
    /bin/sleep 1
    # EX_TEMPFAIL (75) comes only with a timeout: -t 0 means fail unless the lock is free now
    run lockf -k -t 0 "$lockfile" /bin/echo "second"
    [ "$status" -eq 75 ]
    # -n is "fail if the lock file does not exist": EX_UNAVAILABLE (69), unrelated to blocking
    run lockf -n -k "$BATS_TEST_TMPDIR/does-not-exist.lock" /bin/echo "second"
    [ "$status" -eq 69 ]
    wait "$TEST_BG_PIDS"
    TEST_BG_PIDS=""
    # Without -k the lock file is removed on exit, the unlink race the note warns about
    unkept="$BATS_TEST_TMPDIR/lockf_unkept.lock"
    run lockf "$unkept" /bin/echo "ran"
    [ "$status" -eq 0 ]
    [ ! -e "$unkept" ]
    run lockf -k "$unkept" /bin/echo "ran"
    [ "$status" -eq 0 ]
    [ -e "$unkept" ]
  fi

  # Neither flock(1) nor lockf(1): nothing was tested, which must fail rather than pass
  [ "$tested" -eq 1 ]
}
