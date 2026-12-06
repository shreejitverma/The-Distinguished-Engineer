#!/usr/bin/env bats
# shellcheck disable=SC2016 # single-quoted code is expanded by the shell under test, not by bats
# shellcheck disable=SC2312 # field and table_value only read the log; an empty result fails the numeric test that uses it
# Tests for iotool, profile.sh and classify.sh: classify pipeline stages as CPU-bound or blocked.
# Assert CPU work and wait events on live workloads. Assert utilization ratios on fixed logs.

setup_file() {
  "$BATS_TEST_DIRNAME/build.sh" "$BATS_FILE_TMPDIR"
}

setup() {
  load ../lib/lab
  LAB="$BATS_TEST_DIRNAME"
  T="$BATS_FILE_TMPDIR/iotool"
  export IOTOOL=$T
  LOG=$BATS_TEST_TMPDIR/stages.log
}

teardown() {
  if [ -n "${barrier_pid-}" ]; then
    kill "$barrier_pid" 2>/dev/null || :
    wait "$barrier_pid" 2>/dev/null || :
  fi
}

# field LABEL KEY: print KEY's value from the first log line whose label is LABEL.
field() {
  awk -v want="label=$1" -v key="$2" '
    $1 == want { for (i = 1; i <= NF; i++) { split($i, kv, "="); if (kv[1] == key) { print kv[2]; exit } } }
  ' "$LOG"
}

# table_value LABEL COLUMN: print a column of classify.sh output for a stage.
table_value() {
  printf '%s\n' "$output" | awk -v want="$1" -v col="$2" '$1 == want { print $col }'
}

pipeline_value() {
  printf '%s\n' "$output" | sed -n "s/.* $1=\\([0-9.]*\\).*/\\1/p"
}

# Start each stage through a gate. A serial launcher cannot reach all the ready FIFOs.
profile_concurrently() {
  local mode=$1 n=$2 label
  shift 2
  export REAL_IOTOOL="$T" STAGE_GATE="$BATS_TEST_TMPDIR/gate"
  mkdir "$STAGE_GATE"
  for label; do
    mkfifo "$STAGE_GATE/$label.ready" "$STAGE_GATE/$label.go"
  done
  cat >"$STAGE_GATE/iotool" <<'EOF'
#!/bin/sh
if [ "$1" = timed ]; then
  printf '%s\n' ready >"$STAGE_GATE/$2.ready" || exit 2
  IFS= read -r start <"$STAGE_GATE/$2.go" || exit 2
  [ "$start" = start ] || exit 2
fi
exec "$REAL_IOTOOL" "$@"
EOF
  chmod +x "$STAGE_GATE/iotool"
  (
    for label; do
      IFS= read -r ready <"$STAGE_GATE/$label.ready" || exit 2
      [ "$ready" = ready ] || exit 2
    done
    for label; do
      printf '%s\n' start >"$STAGE_GATE/$label.go" || exit 2
    done
  ) 3>&- &
  barrier_pid=$!
  IOTOOL="$STAGE_GATE/iotool" run_lab "$LAB/profile.sh" "$mode" "$BATS_TEST_TMPDIR" "$n"
  [ "$status" -eq 0 ]
  wait "$barrier_pid"
  barrier_pid=
}

@test "burn accrues the requested CPU time even when the process is preempted" {
  run_lab_c 'STAGETIME_LOG=$1/log; export STAGETIME_LOG; "$2" timed burn "$2" burn 300' sh "$BATS_TEST_TMPDIR" "$T"
  [ "$status" -eq 0 ]
  LOG=$BATS_TEST_TMPDIR/log
  cpu=$(field burn cpu_us)
  wall=$(($(field burn end_us) - $(field burn start_us)))
  [ "$cpu" -ge 280000 ]
  [ "$wall" -ge 280000 ]
}

@test "a sleeping process uses almost no CPU however long it waits" {
  run_lab_c 'STAGETIME_LOG=$1/log; export STAGETIME_LOG; "$2" timed nap /bin/sleep 1' sh "$BATS_TEST_TMPDIR" "$T"
  [ "$status" -eq 0 ]
  LOG=$BATS_TEST_TMPDIR/log
  wall=$(($(field nap end_us) - $(field nap start_us)))
  [ "$wall" -ge 1000000 ]
  [ "$(field nap cpu_us)" -lt 100000 ]
}

@test "timed passes the command's exit status through and logs a signal death as 128 plus N" {
  run_lab_c 'STAGETIME_LOG=$1/log; export STAGETIME_LOG; "$2" timed bad sh -c "exit 7"' sh "$BATS_TEST_TMPDIR" "$T"
  [ "$status" -eq 7 ]
  LOG=$BATS_TEST_TMPDIR/log
  [ "$(field bad status)" = 7 ]
  run_lab_c 'STAGETIME_LOG=$1/log2; export STAGETIME_LOG; "$2" timed killed sh -c "kill -TERM \$\$"' sh "$BATS_TEST_TMPDIR" "$T"
  [ "$status" -eq 143 ]
  LOG=$BATS_TEST_TMPDIR/log2
  [ "$(field killed signal)" = 15 ]
}

@test "timed without STAGETIME_LOG refuses to run" {
  run_lab_c 'unset STAGETIME_LOG; "$1" timed x true' sh "$T"
  [ "$status" -eq 2 ]
}

@test "CPU-bound pipeline: the filter burns the requested CPU time and dominates CPU work" {
  run_lab "$LAB/profile.sh" cpu "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  # 8 blocks x 100 ms of spin is at least 800 ms of CPU by construction
  cpu=$(table_value filter 3)
  [ "$cpu" -ge 790 ]
  [ "$cpu" -gt "$(table_value gen 3)" ]
  [ "$cpu" -gt "$(table_value sink 3)" ]
}

@test "I/O-bound pipeline launches all three stages and the filter performs all eight waits" {
  profile_concurrently io 3 gen filter sink
  # 8 blocks x 125 ms of sleep in one stage is at least 1000 ms of wall time
  [ "$(pipeline_value wall_ms)" -ge 1000 ]
  for label in gen filter sink; do
    [ "$(field "$label" status)" = 0 ]
  done
}

@test "backpressure: a fast producer is held back by a slow consumer and spends the time blocked, not computing" {
  run_lab "$LAB/profile.sh" io "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  LOG=$BATS_TEST_TMPDIR/stages.log
  gen_wall=$((($(field gen end_us) - $(field gen start_us)) / 1000))
  # 512 KiB cannot fit in a pipe, so gen cannot finish until the reader has drained most of it (>= 6 of 8 sleeps)
  [ "$gen_wall" -ge 500 ]
  [ "$(table_value gen 3)" -lt 150 ]
}

@test "balanced pipeline launches both CPU stages and each accounts for its work" {
  profile_concurrently balanced 4 gen filter1 filter2 sink
  [ "$(pipeline_value wall_ms)" -ge 800 ]
  [ "$(table_value filter1 3)" -ge 790 ]
  [ "$(table_value filter2 3)" -ge 790 ]
  [ "$(field filter1 status)" = 0 ]
  [ "$(field filter2 status)" = 0 ]
}

@test "CPU-bound fan-out starts all four jobs before waiting and accounts for all CPU work" {
  profile_concurrently fanout-cpu 4 job1 job2 job3 job4
  for i in 1 2 3 4; do
    [ "$(table_value "job$i" 3)" -ge 480 ]
  done
}

@test "I/O-bound fan-out starts eight jobs before waiting and each completes its sleep" {
  profile_concurrently fanout-io 8 job1 job2 job3 job4 job5 job6 job7 job8
  for i in 1 2 3 4 5 6 7 8; do
    [ "$(table_value "job$i" 2)" -ge 1000 ]
    [ "$(field "job$i" status)" = 0 ]
  done
}

@test "early exit: when the consumer leaves, the endless producer is stopped by SIGPIPE or a write error" {
  run_lab "$LAB/profile.sh" early-exit "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  LOG=$BATS_TEST_TMPDIR/stages.log
  gen_status=$(field gen status)
  # SIGPIPE gives 141; ksh93u+m joins stages with sockets and may instead fail the write (status 1)
  case $gen_status in
    141 | 1) ;;
    *) false ;;
  esac
  [ "$(field gen start_us)" -lt "$(field gen end_us)" ]
  [ "$(table_value gen 2)" -lt 5000 ]
}

@test "classify.sh thresholds: busy >= 0.80 is cpu-bound, < 0.20 is blocked, between is mixed" {
  {
    printf 'label=a start_us=0 end_us=1000000 cpu_us=900000 user_us=900000 sys_us=0 nvcsw=0 nivcsw=0 status=0 signal=0\n'
    printf 'label=b start_us=0 end_us=1000000 cpu_us=100000 user_us=100000 sys_us=0 nvcsw=0 nivcsw=0 status=0 signal=0\n'
    printf 'label=c start_us=0 end_us=1000000 cpu_us=500000 user_us=500000 sys_us=0 nvcsw=0 nivcsw=0 status=0 signal=0\n'
  } >"$BATS_TEST_TMPDIR/fixed.log"
  run_lab "$LAB/classify.sh" "$BATS_TEST_TMPDIR/fixed.log"
  [ "$status" -eq 0 ]
  [ "$(table_value a 5)" = cpu-bound ]
  [ "$(table_value b 5)" = blocked ]
  [ "$(table_value c 5)" = mixed ]
  [ "$(table_value a 4)" = 0.90 ]
  [ "$(pipeline_value overlap)" = 1.50 ]
  case $output in
    *"bottleneck: a (cpu-bound)"*) ;;
    *) false ;;
  esac
}

@test "classify.sh reports a pipeline of only idle stages as having no busy stage" {
  {
    printf 'label=x start_us=0 end_us=2000000 cpu_us=1000 user_us=1000 sys_us=0 nvcsw=0 nivcsw=0 status=0 signal=0\n'
    printf 'label=y start_us=0 end_us=2000000 cpu_us=2000 user_us=2000 sys_us=0 nvcsw=0 nivcsw=0 status=0 signal=0\n'
  } >"$BATS_TEST_TMPDIR/idle.log"
  run_lab "$LAB/classify.sh" "$BATS_TEST_TMPDIR/idle.log"
  [ "$status" -eq 0 ]
  case $output in
    *"bottleneck: none is busy"*) ;;
    *) false ;;
  esac
}

@test "classify.sh and profile.sh reject bad input with status 2" {
  run_lab "$LAB/classify.sh" "$BATS_TEST_TMPDIR/does-not-exist.log"
  [ "$status" -eq 2 ]
  run_lab "$LAB/profile.sh" bogus "$BATS_TEST_TMPDIR"
  [ "$status" -eq 2 ]
}

@test "the shell under test runs a three-stage pipeline of external stages" {
  run_lab_c '"$1" gen 200000 65536 | "$1" filter 0 0 65536 | cat | wc -c' sh "$T"
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | tr -d ' ')" = 200000 ]
}
