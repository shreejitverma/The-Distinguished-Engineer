#!/usr/bin/env bats
# shellcheck disable=SC2016 # single-quoted code is expanded by the shell under test, not by bats
# shellcheck disable=SC2312 # field and table_value only read the log; an empty result fails the numeric test that uses it
# Tests for iotool, profile.sh and classify.sh: classify pipeline stages as CPU-bound or blocked.
# Every timing bound is one-sided and has at least one second of slack; ratios are asserted
# only on synthetic logs, where they are exact.

setup() {
  load ../lib/lab
  LAB="$BATS_TEST_DIRNAME"
  T=$("$LAB/build.sh" "$BATS_TEST_TMPDIR")
  export IOTOOL=$T
  LOG=$BATS_TEST_TMPDIR/stages.log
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

ncpu() {
  getconf _NPROCESSORS_ONLN 2>/dev/null || nproc
}

@test "burn keeps a CPU busy: CPU time is at least the request and nearly all of the wall time" {
  run_lab_c 'STAGETIME_LOG=$1/log; export STAGETIME_LOG; "$2" timed burn "$2" burn 300' sh "$BATS_TEST_TMPDIR" "$T"
  [ "$status" -eq 0 ]
  LOG=$BATS_TEST_TMPDIR/log
  cpu=$(field burn cpu_us)
  wall=$(($(field burn end_us) - $(field burn start_us)))
  [ "$cpu" -ge 280000 ]
  # busy fraction >= 0.5 even on a loaded host; a sleeping process would be near 0
  [ $((cpu * 2)) -ge "$wall" ]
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

@test "CPU-bound pipeline: only the filter burns CPU and it is named the bottleneck" {
  run_lab "$LAB/profile.sh" cpu "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  # 8 blocks x 100 ms of spin is at least 800 ms of CPU by construction
  [ "$(table_value filter 3)" -ge 790 ]
  [ "$(table_value gen 3)" -lt 150 ]
  [ "$(table_value sink 3)" -lt 150 ]
  case $output in
    *"bottleneck: filter ("*) ;;
    *) false ;;
  esac
}

@test "I/O-bound pipeline: no stage is busy, the wall time is the sum of the waits, and the stages overlap in time" {
  run_lab "$LAB/profile.sh" io "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  # 8 blocks x 125 ms of sleep in one stage is at least 1000 ms of wall time
  [ "$(pipeline_value wall_ms)" -ge 1000 ]
  [ "$(table_value gen 3)" -lt 150 ]
  [ "$(table_value filter 3)" -lt 150 ]
  [ "$(table_value sink 3)" -lt 150 ]
  case $output in
    *"bottleneck: none is busy"*) ;;
    *) false ;;
  esac
  # all stages run at once: the sink started before the producer finished
  LOG=$BATS_TEST_TMPDIR/stages.log
  [ "$(field sink start_us)" -lt "$(field gen end_us)" ]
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

@test "balanced pipeline: two CPU stages cannot finish faster than one stage's CPU, and overlap when cores allow" {
  run_lab "$LAB/profile.sh" balanced "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$(pipeline_value wall_ms)" -ge 800 ]
  [ "$(table_value filter1 3)" -ge 790 ]
  [ "$(table_value filter2 3)" -ge 790 ]
  overlap=$(pipeline_value overlap)
  cpus=$(ncpu)
  if [ "$cpus" -ge 2 ]; then
    # sum of CPU (1.6 s) over wall: 1.0 would mean the stages ran one after the other
    awk -v o="$overlap" 'BEGIN { exit !(o > 1.2) }'
  fi
  # one core cannot deliver more CPU-seconds than wall-seconds
  awk -v o="$overlap" -v c="$cpus" 'BEGIN { exit !(o <= c + 0.5) }'
}

@test "fan-out of CPU-bound jobs scales with cores, never beyond them" {
  run_lab "$LAB/profile.sh" fanout-cpu "$BATS_TEST_TMPDIR" 4
  [ "$status" -eq 0 ]
  for i in 1 2 3 4; do
    [ "$(table_value "job$i" 3)" -ge 480 ]
  done
  overlap=$(pipeline_value overlap)
  cpus=$(ncpu)
  if [ "$cpus" -ge 2 ]; then
    awk -v o="$overlap" 'BEGIN { exit !(o > 1.3) }'
  fi
  awk -v o="$overlap" -v c="$cpus" 'BEGIN { exit !(o <= c + 0.5) }'
}

@test "fan-out of I/O-bound jobs does not need cores: eight 1 s sleeps finish in about one second" {
  run_lab "$LAB/profile.sh" fanout-io "$BATS_TEST_TMPDIR" 8
  [ "$status" -eq 0 ]
  wall=$(pipeline_value wall_ms)
  # serial would take 8 s; the bound keeps three seconds of slack for a stalled runner
  [ "$wall" -ge 1000 ]
  [ "$wall" -lt 4000 ]
  for i in 1 2 3 4 5 6 7 8; do
    [ "$(table_value "job$i" 3)" -lt 100 ]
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
