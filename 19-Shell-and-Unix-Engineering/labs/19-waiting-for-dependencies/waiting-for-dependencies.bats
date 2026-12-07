#!/usr/bin/env bats
# Lab for the note Waiting-for-Dependencies.
# svc.c plays the dependency; wait-for.sh, naive-wait.sh, entrypoint.sh and devtcp-probe.sh
# run under the shell under test (LAB_SHELL); only the C helper and the awk calls are shell-independent.

setup_file() {
  export SVC="$BATS_FILE_TMPDIR/svc"
  "${CC:-cc}" -O1 -Wall -Wextra -Werror -o "$SVC" "$BATS_TEST_DIRNAME/svc.c"
}

setup() {
  load ../lib/lab
  LAB="$BATS_TEST_DIRNAME"
  SVC_PID=
  BG_PID=
}

teardown() {
  # stop only what this test started; the helper also exits by itself after RUN_FOR
  for pid in "$SVC_PID" "$BG_PID"; do
    if [ -n "$pid" ]; then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
    fi
  done
}

# start_svc LISTEN_AFTER READY_AFTER RUN_FOR [mute]: start the dependency in the background and set PORT.
start_svc() {
  "$SVC" serve "$BATS_TEST_TMPDIR/port" "$@" 3>&- &
  SVC_PID=$!
  lab_poll 5 test -s "$BATS_TEST_TMPDIR/port"
  PORT=$(cat "$BATS_TEST_TMPDIR/port")
}

# probe MODE: one probe of the dependency, through the C helper (shell independent)
probe() {
  "$SVC" probe "$1" 127.0.0.1 "$PORT" 500
}

@test "a port nobody listens on is refused immediately, then opens when the service binds" {
  start_svc 3 0 12
  run probe tcp
  [ "$status" -eq 1 ]
  [ "$output" = refused ]
  lab_poll 10 probe tcp
  run probe tcp
  [ "$status" -eq 0 ]
  [ "$output" = open ]
}

@test "an open port is not a ready service: a listener that never accepts still completes the handshake" {
  start_svc 0 0 12 mute
  lab_poll 5 probe tcp
  run probe tcp
  [ "$status" -eq 0 ]
  [ "$output" = open ]
  run probe app
  [ "$status" -eq 1 ]
  [ "$output" = silent ]
}

@test "a service that listens early answers loading, then ready: the protocol check lags the port check" {
  start_svc 0 4 14
  lab_poll 5 probe tcp
  run probe app
  [ "$status" -eq 1 ]
  [ "$output" = loading ]
  lab_poll 10 probe app
  run probe app
  [ "$status" -eq 0 ]
  [ "$output" = ready ]
}

@test "wait-for.sh returns 0 after a late dependency starts listening, having failed at least once" {
  start_svc 3 0 14
  start=$(date +%s)
  run_lab "$LAB/wait-for.sh" -t 20 -i 1 -- "$SVC" probe tcp 127.0.0.1 "$PORT" 500
  end=$(date +%s)
  [ "$status" -eq 0 ]
  [[ $output == *"attempt 1 failed (status 1)"* ]]
  [[ $output == *"ready after "* ]]
  [ $((end - start)) -ge 1 ]
  [ $((end - start)) -le 15 ]
}

@test "wait-for.sh gives up with status 124 at the deadline and reports the attempts" {
  start=$(date +%s)
  run_lab "$LAB/wait-for.sh" -t 2 -i 1 -- false
  end=$(date +%s)
  [ "$status" -eq 124 ]
  [[ $output == *"timed out after 2s"* ]]
  [[ $output == *"last status 1"* ]]
  [ $((end - start)) -ge 2 ]
  [ $((end - start)) -le 8 ]
}

@test "wait-for.sh clips the last sleep to the remaining budget instead of overshooting the deadline" {
  start=$(date +%s)
  run_lab "$LAB/wait-for.sh" -q -t 2 -i 10 -- false
  end=$(date +%s)
  [ "$status" -eq 124 ]
  [ -z "$output" ]
  [ $((end - start)) -le 6 ]
}

@test "wait-for.sh waits for a file that appears later, the check is any command" {
  ready="$BATS_TEST_TMPDIR/ready"
  (/bin/sleep 2 && : >"$ready") 3>&- &
  BG_PID=$!
  run_lab "$LAB/wait-for.sh" -t 15 -i 1 -- test -e "$ready"
  [ "$status" -eq 0 ]
  [[ $output == *"attempt 1 failed"* ]]
  [ -e "$ready" ]
}

@test "wait-for.sh rejects bad usage with status 2 and -q silences progress" {
  run_lab "$LAB/wait-for.sh" -t abc -- true
  [ "$status" -eq 2 ]
  run_lab "$LAB/wait-for.sh" -t 5
  [ "$status" -eq 2 ]
  run_lab "$LAB/wait-for.sh" -q -t 5 -- true
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "backoff doubles to the cap and fixed delays stay fixed; the cap applies only with -b" {
  run_lab "$LAB/wait-for.sh" -S 6 -i 1 -m 8 -b
  [ "$status" -eq 0 ]
  [ "$output" = "1 2 4 8 8 8" ]
  run_lab "$LAB/wait-for.sh" -S 3 -i 2
  [ "$output" = "2 2 2" ]
  run_lab "$LAB/wait-for.sh" -S 3 -i 5 -m 3
  [ "$output" = "5 5 5" ]
  run_lab "$LAB/wait-for.sh" -S 2 -i 40 -m 10 -b
  [ "$output" = "10 10" ]
}

@test "full jitter draws whole seconds inside [0, delay] and is not constant" {
  run_lab "$LAB/wait-for.sh" -S 40 -i 8 -m 8 -b -j
  [ "$status" -eq 0 ]
  distinct=
  for n in $output; do
    [ "$n" -ge 0 ]
    [ "$n" -le 8 ]
    case " $distinct " in
      *" $n "*) ;;
      *) distinct="$distinct $n" ;;
    esac
  done
  count=$(wc -w <<<"$distinct")
  [ "$count" -ge 2 ]
}

@test "two clients seeded alike draw the same jitter, in every awk installed here except an arc4random mawk" {
  local info flavor
  awks=$(lab_awks)
  for cmd in $(tr " " "#" <<<"$awks"); do
    IFS=' ' read -r -a words <<<"${cmd//#/ }"
    a=$("${words[@]}" 'BEGIN { srand(42); printf "%d\n", rand() * 1000000 }')
    b=$("${words[@]}" 'BEGIN { srand(42); printf "%d\n", rand() * 1000000 }')
    info=
    flavor=$(lab_awk_flavor "${words[@]}")
    if [ "$flavor" = mawk ]; then
      info=$("${words[@]}" -W version 2>&1 </dev/null) || true
    fi
    case $info in
      # A mawk that draws from arc4random takes no seed: srand(42) is recorded and ignored, so two
      # clients differ (Ubuntu 24.04's 20240123; opt-in from 20240716, Debian #1075717).
      *"random-funcs:"*arc4random*) [ "$a" != "$b" ] ;;
      *) [ "$a" = "$b" ] ;;
    esac
  done
}

@test "a trapped TERM ends the backgrounded sleep at once and exits 143" {
  ticks="$BATS_TEST_TMPDIR/ticks"
  # shellcheck disable=SC2016 # the check script belongs to the shell under test
  lab_shell_words
  # shellcheck disable=SC2016 # the check script belongs to the shell under test
  "${LAB_SHELL_WORDS[@]}" "$LAB/wait-for.sh" -q -t 120 -i 20 -- sh -c 'echo x >>"$1"; exit 1' sh "$ticks" 3>&- &
  BG_PID=$!
  lab_poll 10 test -s "$ticks"
  start=$(date +%s)
  kill -TERM "$BG_PID"
  rc=0
  wait "$BG_PID" || rc=$?
  end=$(date +%s)
  BG_PID=
  [ "$rc" -eq 143 ]
  [ $((end - start)) -le 8 ]
}

@test "a trap with a foreground sleep is deferred until the sleep ends (POSIX.1-2024 XCU 2.12)" {
  marker="$BATS_TEST_TMPDIR/marker"
  lab_shell_words
  "${LAB_SHELL_WORDS[@]}" "$LAB/naive-wait.sh" "$marker" 6 >"$BATS_TEST_TMPDIR/naive.out" 3>&- &
  BG_PID=$!
  lab_poll 10 test -e "$marker"
  start=$(date +%s)
  kill -TERM "$BG_PID"
  rc=0
  wait "$BG_PID" || rc=$?
  end=$(date +%s)
  BG_PID=
  [ "$rc" -eq 143 ]
  out=$(cat "$BATS_TEST_TMPDIR/naive.out")
  [ "$out" = terminated ]
  [ $((end - start)) -ge 3 ]
}

@test "entrypoint.sh waits for readiness, then execs the application in the same process" {
  start_svc 2 3 20
  # shellcheck disable=SC2030,SC2031 # each @test runs in its own subshell; these exports are for the script under test
  export SVC DEP_PORT="$PORT" DEP_TIMEOUT=15
  lab_shell_words
  "${LAB_SHELL_WORDS[@]}" "$LAB/entrypoint.sh" /bin/sh -c 'echo "$$"' >"$BATS_TEST_TMPDIR/app.out" 2>"$BATS_TEST_TMPDIR/app.err" 3>&- &
  BG_PID=$!
  rc=0
  wait "$BG_PID" || rc=$?
  pid=$BG_PID
  BG_PID=
  [ "$rc" -eq 0 ]
  out=$(cat "$BATS_TEST_TMPDIR/app.out")
  [ "$out" = "$pid" ]
  grep -q 'ready after' "$BATS_TEST_TMPDIR/app.err"
}

@test "entrypoint.sh does not start the application when the dependency never becomes ready" {
  start_svc 8 0 10
  # shellcheck disable=SC2030,SC2031 # each @test runs in its own subshell; these exports are for the script under test
  export SVC DEP_PORT="$PORT" DEP_TIMEOUT=2
  # shellcheck disable=SC2016 # the application script belongs to the shell under test
  run_lab "$LAB/entrypoint.sh" /bin/sh -c ': >"$1"' sh "$BATS_TEST_TMPDIR/app-ran"
  [ "$status" -eq 124 ]
  [[ $output == *"timed out"* ]]
  [ ! -e "$BATS_TEST_TMPDIR/app-ran" ]
}

@test "/dev/tcp is a bash, ksh93, and yash feature: elsewhere the redirection fails even against an open port" {
  start_svc 3 0 14
  run_lab "$LAB/devtcp-probe.sh" 127.0.0.1 "$PORT"
  [ "$status" -ne 0 ]
  lab_poll 10 probe tcp
  run_lab "$LAB/devtcp-probe.sh" 127.0.0.1 "$PORT"
  # yash implements /dev/tcp as "socket redirection", also under -o posix (yash 2.58.1 manual)
  case $(lab_shell_family) in
    bash | ksh93 | yash) [ "$status" -eq 0 ] ;;
    dash | zsh | zsh-sh | busybox | posh | mksh) [ "$status" -ne 0 ] ;;
    *) false ;;
  esac
}

@test "the jitter seed stays inside 0..2147483647 for a large PID, even in a shell with 32-bit arithmetic" {
  # 50000 * 7919 on top of today's epoch second passes 2^31 - 1: mksh, whose arithmetic is 32-bit,
  # wrapped that sum negative when the shell did it, and Debian's arm64 mawk then drew one value.
  # shellcheck disable=SC2016 # the code belongs to the shell under test
  run_lab_c 'WAIT_FOR_LIB=1; . "$1"; wait_for_seed 1 50000; wait_for_seed 40 4194304' sh "$LAB/wait-for.sh"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  for seed in "${lines[@]}"; do
    [[ $seed =~ ^[0-9]+$ ]]
    [ "$seed" -le 2147483647 ]
  done
  [ "${lines[0]}" != "${lines[1]}" ]
}
