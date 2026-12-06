#!/usr/bin/env bats
# Tests for the shell versus awk versus compiled cost comparison: the timing harness, the three
# implementations of one workload, the break-even arithmetic, and the measured cost ratios.
# Ratio tests compare the minimum CPU time of interleaved runs, which waiting for a busy CPU does
# not inflate, and keep a margin of about 2x or more below the lowest ratio measured in any matrix
# shell, with and without 4x CPU oversubscription.

setup_file() {
  CC_CMD="${CC:-cc}"
  for prog in timeit noop lcg linesum; do
    out=$prog
    [ "$prog" = lcg ] && out=lcg_c
    "$CC_CMD" -std=c99 -D_POSIX_C_SOURCE=200809L -O2 -Wall -Wextra -pedantic -Werror \
      "$BATS_TEST_DIRNAME/$prog.c" -o "$BATS_FILE_TMPDIR/$out"
  done
}

setup() {
  load ../lib/lab
  BIN="$BATS_FILE_TMPDIR"
  TIMEIT="$BIN/timeit"
  NOOP="$BIN/noop"
  LCG_C="$BIN/lcg_c"
  LINESUM_C="$BIN/linesum"
  BENCH="$BATS_TEST_DIRNAME/bench.sh"
  LCG_SH="$BATS_TEST_DIRNAME/lcg.sh"
  LCG_AWK="$BATS_TEST_DIRNAME/lcg.awk"
  LINESUM_SH="$BATS_TEST_DIRNAME/linesum.sh"
  SPAWN_LOOP="$BATS_TEST_DIRNAME/spawn_loop.sh"
}

# kv KEY LINE: print the value of KEY=value from a key=value line.
kv() {
  local rest=${2#*"$1"=}
  printf '%s\n' "${rest%% *}"
}

# perit_ps WORD...: run bench.sh perit under the shell under test and print the picoseconds per iteration.
perit_ps() {
  run_lab "$BENCH" perit "$TIMEIT" "$@"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output"
}

@test "timeit measures wall-clock time: two runs of a one second sleep take at least one second each" {
  local runs min_ns median_ns cpu_ns
  run "$TIMEIT" -n 2 -- /bin/sleep 1
  [ "$status" -eq 0 ]
  runs=$(kv runs "$output")
  min_ns=$(kv min_ns "$output")
  median_ns=$(kv median_ns "$output")
  cpu_ns=$(kv median_cpu_ns "$output")
  [ "$runs" = 2 ]
  [ "$min_ns" -ge 1000000000 ]
  [ "$median_ns" -lt 4000000000 ]
  # a sleeping child spends its second off the CPU, so its CPU time is a small fraction of it
  [ "$cpu_ns" -lt 500000000 ]
}

@test "timeit reports N runs and a minimum that does not exceed the median" {
  local runs min_ns median_ns min_cpu_ns median_cpu_ns
  run "$TIMEIT" -n 7 -- "$NOOP"
  [ "$status" -eq 0 ]
  [[ $output =~ ^runs=7\ min_ns=[0-9]+\ median_ns=[0-9]+\ min_cpu_ns=[0-9]+\ median_cpu_ns=[0-9]+$ ]]
  runs=$(kv runs "$output")
  min_ns=$(kv min_ns "$output")
  median_ns=$(kv median_ns "$output")
  [ "$runs" = 7 ]
  [ "$min_ns" -gt 0 ]
  [ "$min_ns" -le "$median_ns" ]
  min_cpu_ns=$(kv min_cpu_ns "$output")
  median_cpu_ns=$(kv median_cpu_ns "$output")
  [ "$min_cpu_ns" -le "$median_cpu_ns" ]
}

@test "timeit fails loudly on a non-zero exit, a missing command, a fatal signal, and bad usage" {
  run "$TIMEIT" -n 1 -- "$NOOP" 7
  [ "$status" -eq 3 ]
  [[ $output == *"exited with status 7"* ]]
  run "$TIMEIT" -n 1 -- "$BATS_TEST_TMPDIR/no-such-command"
  [ "$status" -eq 2 ]
  [[ $output == *"cannot spawn"* ]]
  # shellcheck disable=SC2016 # $$ belongs to the child shell
  run "$TIMEIT" -n 1 -- /bin/sh -c 'kill -KILL $$'
  [ "$status" -eq 4 ]
  [[ $output == *"killed by signal 9"* ]]
  run "$TIMEIT" -n 0 -- "$NOOP"
  [ "$status" -eq 1 ]
  run "$TIMEIT"
  [ "$status" -eq 1 ]
}

@test "the C, awk, and shell implementations of the lcg workload agree" {
  local n expected awk_cmd awks
  awks=$(lab_awks)
  for pair in "0 1" "1 149" "1000 18884" "100000 40222"; do
    n=${pair% *}
    expected=${pair#* }
    run "$LCG_C" "$n"
    [ "$status" -eq 0 ]
    [ "$output" = "$expected" ]
    run_lab "$LCG_SH" "$n"
    [ "$status" -eq 0 ]
    [ "$output" = "$expected" ]
    while IFS= read -r awk_cmd; do
      # shellcheck disable=SC2086,SC2248 # awk_cmd may be "busybox awk": a command plus an argument
      run $awk_cmd -f "$LCG_AWK" "$n"
      [ "$status" -eq 0 ]
      [ "$output" = "$expected" ]
    done <<<"$awks"
  done
}

@test "the C, awk, and shell read-loop implementations of the line sum agree" {
  local file=$BATS_TEST_TMPDIR/lines awk_cmd awks
  awks=$(lab_awks)
  awk 'BEGIN { for (i = 1; i <= 1000; i++) print i, i % 7 }' >"$file"
  run "$LINESUM_C" <"$file"
  [ "$status" -eq 0 ]
  [ "$output" = 3003 ]
  run "$LINESUM_C" "$file"
  [ "$status" -eq 0 ]
  [ "$output" = 3003 ]
  run "$LINESUM_C" "$BATS_TEST_TMPDIR/no-such-file"
  [ "$status" -eq 1 ]
  run_lab "$LINESUM_SH" "$file"
  [ "$status" -eq 0 ]
  [ "$output" = 3003 ]
  while IFS= read -r awk_cmd; do
    # shellcheck disable=SC2016,SC2086,SC2248 # $2 belongs to the awk program; awk_cmd may be "busybox awk"
    run $awk_cmd '{ s += $2 } END { print s }' "$file"
    [ "$status" -eq 0 ]
    [ "$output" = 3003 ]
  done <<<"$awks"
  : >"$BATS_TEST_TMPDIR/empty"
  run_lab "$LINESUM_SH" "$BATS_TEST_TMPDIR/empty"
  [ "$output" = 0 ]
}

@test "break-even arithmetic rounds up, and reports never and zero in the degenerate cases" {
  run_lab "$BENCH" breakeven 1000000 300000 20000
  [ "$status" -eq 0 ]
  [ "$output" = 3572 ]
  run_lab "$BENCH" breakeven 2800 300000 20000
  [ "$output" = 10 ]
  run_lab "$BENCH" breakeven 1000000 20000 300000
  [ "$output" = never ]
  run_lab "$BENCH" breakeven 1000000 300000 300000
  [ "$output" = never ]
  run_lab "$BENCH" breakeven 0 300000 20000
  [ "$output" = 0 ]
  run_lab "$BENCH" breakeven -5000 300000 20000
  [ "$output" = 0 ]
}

@test "bench.sh rejects an unknown mode and missing arguments with status 1, and fails when the benchmarked command fails" {
  run_lab "$BENCH" nonsense
  [ "$status" -eq 1 ]
  [[ $output == *"unknown mode"* ]]
  run_lab "$BENCH" breakeven 1 2
  [ "$status" -eq 1 ]
  run_lab "$BENCH" perit "$TIMEIT" 3
  [ "$status" -eq 1 ]
  run_lab "$BENCH" perit "$TIMEIT" 1 10 "$NOOP" 5
  [ "$status" -ne 0 ]
}

@test "a shell arithmetic loop costs at least 20 times more per iteration than the same loop in C" {
  local c_ps sh_ps
  lab_shell_words
  c_ps=$(perit_ps 4 6000000 "$LCG_C")
  sh_ps=$(perit_ps 4 5000 "${LAB_SHELL_WORDS[@]}" "$LCG_SH")
  [ "$c_ps" -gt 0 ]
  # lowest measured: 345x (ksh93u+m on Debian)
  [ "$sh_ps" -ge $((c_ps * 20)) ]
}

@test "an awk loop costs at least 3 times more per iteration than the same loop in C" {
  local c_ps awk_ps awk_n
  case $(lab_awk_flavor) in
    busybox) awk_n=50000 ;;
    *) awk_n=400000 ;;
  esac
  c_ps=$(perit_ps 4 6000000 "$LCG_C")
  awk_ps=$(perit_ps 4 "$awk_n" awk -f "$LCG_AWK")
  [ "$c_ps" -gt 0 ]
  # lowest measured: 12x (mawk 1.3.4 on Debian and Ubuntu)
  [ "$awk_ps" -ge $((c_ps * 3)) ]
}

@test "one external command per iteration costs at least 4 times more than one in-process iteration" {
  local loop_ps sh_ps
  lab_shell_words
  sh_ps=$(perit_ps 4 5000 "${LAB_SHELL_WORDS[@]}" "$LCG_SH")
  loop_ps=$(perit_ps 4 40 "${LAB_SHELL_WORDS[@]}" "$SPAWN_LOOP" "$NOOP")
  [ "$sh_ps" -gt 0 ]
  # lowest measured: 14x (yash 2.58.1 on Alpine, whose arithmetic loop is the slowest); about 400x on macOS
  [ "$loop_ps" -ge $((sh_ps * 4)) ]
}

@test "a shell loop iteration that spawns a no-op costs at least half of a direct spawn of the same program" {
  local spawn loop_ns
  lab_shell_words
  run "$TIMEIT" -n 40 -- "$NOOP"
  [ "$status" -eq 0 ]
  spawn=$(kv min_cpu_ns "$output")
  loop_ns=$(($(perit_ps 4 40 "${LAB_SHELL_WORDS[@]}" "$SPAWN_LOOP" "$NOOP") / 1000))
  [ "$spawn" -gt 1000 ]
  # the child's exec, run and exit are the same CPU work in both; the shell adds its own fork or
  # vfork, wait and loop bookkeeping on top (lowest measured: 1.0x, dash with vfork on glibc)
  [ "$loop_ns" -ge $((spawn / 2)) ]
}

@test "the report prints every measurement as a number and the awk break-even is a count, never, or zero" {
  export BENCH_SHELL="${LAB_SHELL:-sh}"
  run_lab "$BENCH" report "$BIN"
  [ "$status" -eq 0 ]
  local line rows value
  rows=$(printf '%s\n' "$output" | grep -c '^workload=')
  [ "$rows" -eq 8 ]
  for key in "workload=lcg impl=c ps_per_iter" "workload=lcg impl=awk ps_per_iter" \
    "workload=lcg impl=sh ps_per_iter" "workload=spawn impl=sh_loop ns_per_iter" \
    "workload=spawn impl=posix_spawn min_cpu_ns" \
    "workload=startup impl=awk min_cpu_ns" "workload=startup impl=sh min_cpu_ns"; do
    line=$(printf '%s\n' "$output" | grep -F "$key=")
    value=${line#*"$key"=}
    value=${value%% *}
    [[ $value =~ ^[0-9]+$ ]]
    [ "$value" -gt 0 ]
  done
  line=$(printf '%s\n' "$output" | grep -F 'workload=breakeven')
  [[ ${line#*iterations=} =~ ^([0-9]+|never)$ ]]
}
