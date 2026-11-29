#!/usr/bin/env bats
# Tests for the perf-from-the-Shell lab: fold-stacks, leaf-share, diff-folded, stat-csv, perf-gate, perf-wrap.
# perf itself is not required: the fixtures are hand-written in the formats documented by the perf
# source (tools/perf/util/stat-display.c) and by FlameGraph's stackcollapse-perf.pl, and perf-wrap is
# driven through a stub perf that records its argv.

setup() {
  load ../lib/lab
  LAB="$BATS_TEST_DIRNAME"
  FIX="$LAB/fixtures"
  TAB=$(printf '\t')
}

# use_awk IMPL: put a shim named awk first on PATH that runs the given implementation.
use_awk() {
  local impl=$1 shimdir="$BATS_TEST_TMPDIR/awk-shim" path
  mkdir -p "$shimdir"
  if [ "$impl" = "busybox awk" ]; then
    printf '#!/bin/sh\nexec busybox awk "$@"\n' >"$shimdir/awk"
  else
    path=$(command -v "$impl")
    printf '#!/bin/sh\nexec %s "$@"\n' "$path" >"$shimdir/awk"
  fi
  chmod +x "$shimdir/awk"
  PATH="$shimdir:$PATH"
}

expected_folded() {
  printf '%s\n' \
    'V8_WorkerThread;net/http.(*Client).Do;[unknown];[libfoo.so];parse 4000000' \
    'app;main;fib;fib;fib 3000000' \
    'app;main;hash_block 5000000' \
    'app;main;write_all;__libc_write;_raw_spin_lock;native_queued_spin_lock_slowpath 20000000' \
    'swapper 1000000'
}

# ---------------------------------------------------------------- fold-stacks

@test "fold-stacks reverses leaf-first stacks, sums periods, and drops the second event" {
  run_lab "$LAB/fold-stacks.sh" "$FIX/script-fp.txt"
  [ "$status" -eq 0 ]
  # The instructions sample (period 3) would add 3 to hash_block if the event filter were absent.
  want=$(expected_folded)
  [ "$output" = "$want" ]
}

@test "fold-stacks reads standard input when no file is given" {
  run_lab "$LAB/fold-stacks.sh" <"$FIX/script-fp.txt"
  [ "$status" -eq 0 ]
  want=$(expected_folded)
  [ "$output" = "$want" ]
}

@test "fold-stacks gives the same folded stacks under every awk implementation here" {
  local impl impls want n=0
  impls=$(lab_awks)
  impls=$(printf '%s\n' "$impls" | tr ' ' '_')
  for impl in $impls; do
    impl=$(printf '%s' "$impl" | tr '_' ' ')
    (
      use_awk "$impl"
      run_lab "$LAB/fold-stacks.sh" "$FIX/script-fp.txt"
      [ "$status" -eq 0 ]
      want=$(expected_folded)
      [ "$output" = "$want" ]
    )
    n=$((n + 1))
  done
  [ "$n" -ge 1 ]
}

@test "fold-stacks -e selects a non-default event" {
  run_lab "$LAB/fold-stacks.sh" -e instructions "$FIX/script-fp.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "app;main;hash_block 3" ]
}

@test "fold-stacks -p appends the pid to the root frame" {
  run_lab "$LAB/fold-stacks.sh" -p "$FIX/script-fp.txt"
  [ "$status" -eq 0 ]
  local want
  want=$(printf '%s\n' \
    'V8_WorkerThread-2200;net/http.(*Client).Do;[unknown];[libfoo.so];parse 4000000' \
    'app-4101;main;fib;fib;fib 3000000' \
    'app-4101;main;hash_block 5000000' \
    'app-4101;main;write_all;__libc_write;_raw_spin_lock;native_queued_spin_lock_slowpath 20000000' \
    'swapper-0 1000000')
  [ "$output" = "$want" ]
}

@test "fold-stacks -t separates threads of one process" {
  run_lab "$LAB/fold-stacks.sh" -t "$FIX/script-fp.txt"
  [ "$status" -eq 0 ]
  local want
  want=$(printf '%s\n' \
    'V8_WorkerThread-2200/2201;net/http.(*Client).Do;[unknown];[libfoo.so];parse 4000000' \
    'app-4101/4101;main;hash_block 5000000' \
    'app-4101/4101;main;write_all;__libc_write;_raw_spin_lock;native_queued_spin_lock_slowpath 20000000' \
    'app-4101/4102;main;fib;fib;fib 3000000' \
    'swapper-0/0 1000000')
  [ "$output" = "$want" ]
}

@test "fold-stacks handles headers with no slash, no cpu, and no period" {
  run_lab "$LAB/fold-stacks.sh" "$FIX/script-nopid.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "app;main 8" ]
  run_lab "$LAB/fold-stacks.sh" -p "$FIX/script-nopid.txt"
  [ "$output" = "app-?;main 8" ]
  run_lab "$LAB/fold-stacks.sh" -t "$FIX/script-nopid.txt"
  [ "$output" = "$(printf '%s\n' 'app-?/4101;main 7' 'app-?/4102;main 1')" ]
}

@test "fold-stacks rejects an unknown option" {
  run_lab "$LAB/fold-stacks.sh" -z "$FIX/script-fp.txt"
  [ "$status" -eq 2 ]
}

# ---------------------------------------------------------------- leaf-share

@test "leaf-share ranks self time by the leaf frame" {
  run_lab "$LAB/leaf-share.sh" "$FIX/folded-before.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '20000000\t80.0\tnative_queued_spin_lock_slowpath\n5000000\t20.0\thash_block')" ]
}

@test "leaf-share -i credits every frame of a stack once" {
  run_lab "$LAB/leaf-share.sh" -i "$FIX/folded-before.txt"
  [ "$status" -eq 0 ]
  local want
  want=$(printf '%s\n' \
    "25000000${TAB}100.0${TAB}app" \
    "25000000${TAB}100.0${TAB}main" \
    "20000000${TAB}80.0${TAB}__libc_write" \
    "20000000${TAB}80.0${TAB}_raw_spin_lock" \
    "20000000${TAB}80.0${TAB}native_queued_spin_lock_slowpath" \
    "20000000${TAB}80.0${TAB}write_all" \
    "5000000${TAB}20.0${TAB}hash_block")
  [ "$output" = "$want" ]
}

@test "leaf-share -i counts a recursive frame once per stack" {
  run_lab "$LAB/fold-stacks.sh" "$FIX/script-fp.txt"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" >"$BATS_TEST_TMPDIR/folded"
  run_lab "$LAB/leaf-share.sh" -i "$BATS_TEST_TMPDIR/folded"
  [ "$status" -eq 0 ]
  # fib appears three times in one 3000000-period stack: 3000000 of 33000000 is 9.1 percent, not 27.3.
  printf '%s\n' "$output" | grep -Fx "3000000${TAB}9.1${TAB}fib"
  run_lab "$LAB/leaf-share.sh" "$BATS_TEST_TMPDIR/folded"
  printf '%s\n' "$output" | grep -Fx "3000000${TAB}9.1${TAB}fib"
}

@test "leaf-share -n limits the rows and rejects a bad count" {
  run_lab "$LAB/leaf-share.sh" -n 1 "$FIX/folded-before.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '20000000\t80.0\tnative_queued_spin_lock_slowpath')" ]
  run_lab "$LAB/leaf-share.sh" -n x "$FIX/folded-before.txt"
  [ "$status" -eq 2 ]
}

# ---------------------------------------------------------------- diff-folded

@test "diff-folded joins two profiles and zero-fills the missing side" {
  run_lab "$LAB/diff-folded.sh" "$FIX/folded-before.txt" "$FIX/folded-after.txt"
  [ "$status" -eq 0 ]
  local want
  want=$(printf '%s\n' \
    'app;main;compress 0 5000000' \
    'app;main;hash_block 5000000 5000000' \
    'app;main;write_all;__libc_write;_raw_spin_lock;native_queued_spin_lock_slowpath 20000000 10000000')
  [ "$output" = "$want" ]
}

@test "diff-folded -n scales BEFORE to the AFTER total" {
  run_lab "$LAB/diff-folded.sh" -n "$FIX/folded-before.txt" "$FIX/folded-after.txt"
  [ "$status" -eq 0 ]
  local want
  want=$(printf '%s\n' \
    'app;main;compress 0 5000000' \
    'app;main;hash_block 4000000 5000000' \
    'app;main;write_all;__libc_write;_raw_spin_lock;native_queued_spin_lock_slowpath 16000000 10000000')
  [ "$output" = "$want" ]
}

@test "diff-folded treats an empty BEFORE file as all zeros" {
  : >"$BATS_TEST_TMPDIR/empty"
  run_lab "$LAB/diff-folded.sh" "$BATS_TEST_TMPDIR/empty" "$FIX/folded-after.txt"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -Fx 'app;main;compress 0 5000000'
  printf '%s\n' "$output" | grep -Fx 'app;main;hash_block 0 5000000'
}

@test "diff-folded refuses a missing file" {
  run_lab "$LAB/diff-folded.sh" "$FIX/folded-before.txt" "$BATS_TEST_TMPDIR/nope"
  [ "$status" -eq 2 ]
}

# ---------------------------------------------------------------- stat-csv

@test "stat-csv tabulates a clean run and derives IPC" {
  run_lab "$LAB/stat-csv.sh" "$FIX/stat-ok.csv"
  [ "$status" -eq 0 ]
  local want
  want=$(printf '%s\n' \
    "-${TAB}task-clock${TAB}12.50${TAB}100.00${TAB}ok" \
    "-${TAB}context-switches${TAB}31${TAB}100.00${TAB}ok" \
    "-${TAB}cycles${TAB}1000000000${TAB}100.00${TAB}ok" \
    "-${TAB}instructions${TAB}1500000000${TAB}100.00${TAB}ok" \
    "-${TAB}ipc${TAB}1.50${TAB}-${TAB}ok")
  [ "$output" = "$want" ]
}

@test "stat-csv flags multiplexed, not-counted and not-supported events and exits 1" {
  run_lab "$LAB/stat-csv.sh" "$FIX/stat-mux.csv"
  [ "$status" -eq 1 ]
  local want
  want=$(printf '%s\n' \
    "-${TAB}cycles${TAB}8800000${TAB}40.00${TAB}scaled" \
    "-${TAB}instructions${TAB}9680000${TAB}40.00${TAB}scaled" \
    "-${TAB}cache-misses${TAB}<not counted>${TAB}0.00${TAB}not-counted" \
    "-${TAB}branch-misses${TAB}<not supported>${TAB}100.00${TAB}not-supported" \
    "-${TAB}ipc${TAB}1.10${TAB}-${TAB}from-scaled")
  [ "$output" = "$want" ]
}

@test "stat-csv -i keeps the interval timestamp and derives IPC per interval" {
  run_lab "$LAB/stat-csv.sh" -i "$FIX/stat-interval.csv"
  [ "$status" -eq 0 ]
  local want
  want=$(printf '%s\n' \
    "1.001000${TAB}cycles${TAB}500${TAB}100.00${TAB}ok" \
    "1.001000${TAB}instructions${TAB}400${TAB}100.00${TAB}ok" \
    "2.002000${TAB}cycles${TAB}600${TAB}100.00${TAB}ok" \
    "2.002000${TAB}instructions${TAB}300${TAB}100.00${TAB}ok" \
    "1.001000${TAB}ipc${TAB}0.80${TAB}-${TAB}ok" \
    "2.002000${TAB}ipc${TAB}0.50${TAB}-${TAB}ok")
  [ "$output" = "$want" ]
}

@test "stat-csv -s honours another separator" {
  tr ',' ';' <"$FIX/stat-ok.csv" >"$BATS_TEST_TMPDIR/semi.csv"
  run_lab "$LAB/stat-csv.sh" -s ';' "$BATS_TEST_TMPDIR/semi.csv"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -Fx -e "-${TAB}cycles${TAB}1000000000${TAB}100.00${TAB}ok"
  # Read with the default separator the same file is malformed, which proves -s was used above.
  run_lab "$LAB/stat-csv.sh" "$BATS_TEST_TMPDIR/semi.csv"
  [ "$status" -eq 2 ]
}

@test "stat-csv skips comments and blank lines and rejects a short line" {
  printf '%s\n' '# started on a test host' '' '5,,cycles,100,100.00,,' >"$BATS_TEST_TMPDIR/c.csv"
  run_lab "$LAB/stat-csv.sh" "$BATS_TEST_TMPDIR/c.csv"
  [ "$status" -eq 0 ]
  [ "$output" = "-${TAB}cycles${TAB}5${TAB}100.00${TAB}ok" ]
  printf '%s\n' 'cycles,5' >"$BATS_TEST_TMPDIR/bad.csv"
  run_lab "$LAB/stat-csv.sh" "$BATS_TEST_TMPDIR/bad.csv"
  [ "$status" -eq 2 ]
  [[ "$output" == *malformed* ]]
}

@test "stat-csv gives the same table under every awk implementation here" {
  local impl impls want n=0
  impls=$(lab_awks)
  impls=$(printf '%s\n' "$impls" | tr ' ' '_')
  for impl in $impls; do
    impl=$(printf '%s' "$impl" | tr '_' ' ')
    (
      use_awk "$impl"
      run_lab "$LAB/stat-csv.sh" -i "$FIX/stat-interval.csv"
      [ "$status" -eq 0 ]
      [ "${#lines[@]}" -eq 6 ]
      [ "${lines[5]}" = "2.002000${TAB}ipc${TAB}0.50${TAB}-${TAB}ok" ]
    )
    n=$((n + 1))
  done
  [ "$n" -ge 1 ]
}

# ---------------------------------------------------------------- perf-gate

@test "perf-gate follows the kernel's three paranoid thresholds" {
  local row value scope want f
  f="$BATS_TEST_TMPDIR/paranoid"
  for row in \
    "2 count-user 0" "2 profile-user 0" "2 profile-kernel 1" "2 system-wide 1" "2 tracepoint 1" \
    "1 profile-kernel 0" "1 system-wide 1" "1 tracepoint 1" \
    "0 profile-kernel 0" "0 system-wide 0" "0 tracepoint 1" \
    "-1 profile-kernel 0" "-1 system-wide 0" "-1 tracepoint 0"; do
    read -r value scope want <<<"$row"
    printf '%s\n' "$value" >"$f"
    run_lab "$LAB/perf-gate.sh" -f "$f" "$scope"
    if [ "$status" -ne "$want" ]; then
      printf 'paranoid=%s scope=%s: status %s, wanted %s: %s\n' "$value" "$scope" "$status" "$want" "$output" >&2
      false
    fi
  done
}

@test "perf-gate names the errno and the fix when it denies" {
  printf '2\n' >"$BATS_TEST_TMPDIR/p"
  run_lab "$LAB/perf-gate.sh" -f "$BATS_TEST_TMPDIR/p" profile-kernel
  [ "$status" -eq 1 ]
  [ "$output" = "scope=profile-kernel paranoid=2 cap=no verdict=deny errno=EACCES max_paranoid=1" ]
  run_lab "$LAB/perf-gate.sh" -f "$BATS_TEST_TMPDIR/p" tracepoint
  [ "$status" -eq 1 ]
  [ "$output" = "scope=tracepoint paranoid=2 cap=no verdict=deny errno=EPERM max_paranoid=-1" ]
}

@test "perf-gate -c models CAP_PERFMON and allows every scope" {
  printf '2\n' >"$BATS_TEST_TMPDIR/p"
  local scope
  for scope in count-user profile-user profile-kernel system-wide tracepoint; do
    run_lab "$LAB/perf-gate.sh" -f "$BATS_TEST_TMPDIR/p" -c "$scope"
    [ "$status" -eq 0 ]
    [ "$output" = "scope=$scope paranoid=2 cap=yes verdict=allow" ]
  done
}

@test "perf-gate reports no support when the paranoid file is absent, and rejects junk" {
  run_lab "$LAB/perf-gate.sh" -f "$BATS_TEST_TMPDIR/missing" profile-user
  [ "$status" -eq 2 ]
  [[ "$output" == *verdict=unsupported* ]]
  printf 'banana\n' >"$BATS_TEST_TMPDIR/junk"
  run_lab "$LAB/perf-gate.sh" -f "$BATS_TEST_TMPDIR/junk" profile-user
  [ "$status" -eq 2 ]
  printf '2\n' >"$BATS_TEST_TMPDIR/p"
  run_lab "$LAB/perf-gate.sh" -f "$BATS_TEST_TMPDIR/p" bogus-scope
  [ "$status" -eq 2 ]
}

# ---------------------------------------------------------------- perf-wrap

@test "perf-wrap -n prints the command, adding --all-user and --user-callchains only for an unprivileged caller under paranoid 2" {
  printf '2\n' >"$BATS_TEST_TMPDIR/p"
  printf '100000\n' >"$BATS_TEST_TMPDIR/r"
  export PERF_PARANOID_FILE="$BATS_TEST_TMPDIR/p" PERF_MAX_RATE_FILE="$BATS_TEST_TMPDIR/r"
  PERF_WRAP_EUID=1000 run_lab "$LAB/perf-wrap.sh" -n -- sleep 1
  [ "$status" -eq 0 ]
  [ "$output" = "perf record -F 99 --call-graph fp --strict-freq -o perf.data --all-user --user-callchains -- sleep 1" ]
  PERF_WRAP_EUID=0 run_lab "$LAB/perf-wrap.sh" -n -- sleep 1
  [ "$output" = "perf record -F 99 --call-graph fp --strict-freq -o perf.data -- sleep 1" ]
  printf '1\n' >"$BATS_TEST_TMPDIR/p"
  PERF_WRAP_EUID=1000 run_lab "$LAB/perf-wrap.sh" -n -F 497 -g dwarf -o out.data -- sleep 1
  [ "$output" = "perf record -F 497 --call-graph dwarf --strict-freq -o out.data -- sleep 1" ]
}

@test "perf-wrap refuses a rate above the sysctl limit and a host without perf_event support" {
  printf '2\n' >"$BATS_TEST_TMPDIR/p"
  printf '50\n' >"$BATS_TEST_TMPDIR/r"
  PERF_PARANOID_FILE="$BATS_TEST_TMPDIR/p" PERF_MAX_RATE_FILE="$BATS_TEST_TMPDIR/r" \
    run_lab "$LAB/perf-wrap.sh" -n -- sleep 1
  [ "$status" -eq 4 ]
  PERF_PARANOID_FILE="$BATS_TEST_TMPDIR/absent" run_lab "$LAB/perf-wrap.sh" -n -- sleep 1
  [ "$status" -eq 3 ]
}

@test "perf-wrap validates its own arguments" {
  run_lab "$LAB/perf-wrap.sh" -n
  [ "$status" -eq 2 ]
  run_lab "$LAB/perf-wrap.sh" -n -F abc -- true
  [ "$status" -eq 2 ]
  run_lab "$LAB/perf-wrap.sh" -n -F 0 -- true
  [ "$status" -eq 2 ]
  run_lab "$LAB/perf-wrap.sh" -n -g lbr -- true
  [ "$status" -eq 2 ]
}

@test "perf-wrap execs perf with the command words intact and passes its exit status through" {
  local stub="$BATS_TEST_TMPDIR/perf-stub"
  # shellcheck disable=SC2016 # the stub text is meant literally
  printf '%s\n' '#!/bin/sh' 'for a in "$@"; do printf "%s\n" "$a"; done >"$STUB_OUT"' 'exit "${STUB_STATUS:-0}"' >"$stub"
  chmod +x "$stub"
  printf '2\n' >"$BATS_TEST_TMPDIR/p"
  printf '100000\n' >"$BATS_TEST_TMPDIR/r"
  PERF_BIN="$stub" STUB_OUT="$BATS_TEST_TMPDIR/argv" STUB_STATUS=7 \
    PERF_PARANOID_FILE="$BATS_TEST_TMPDIR/p" PERF_MAX_RATE_FILE="$BATS_TEST_TMPDIR/r" PERF_WRAP_EUID=1000 \
    run_lab "$LAB/perf-wrap.sh" -g dwarf -o "$BATS_TEST_TMPDIR/x.data" -- ./app '' 'two words'
  [ "$status" -eq 7 ]
  local want got
  want=$(printf '%s\n' record -F 99 --call-graph dwarf --strict-freq -o "$BATS_TEST_TMPDIR/x.data" --all-user --user-callchains -- ./app '' 'two words')
  got=$(cat "$BATS_TEST_TMPDIR/argv")
  [ "$got" = "$want" ]
}

@test "perf-wrap exits 127 when perf is not installed" {
  printf '2\n' >"$BATS_TEST_TMPDIR/p"
  printf '100000\n' >"$BATS_TEST_TMPDIR/r"
  PERF_BIN=definitely-not-a-perf-binary PERF_PARANOID_FILE="$BATS_TEST_TMPDIR/p" \
    PERF_MAX_RATE_FILE="$BATS_TEST_TMPDIR/r" PERF_WRAP_EUID=0 run_lab "$LAB/perf-wrap.sh" -- true
  [ "$status" -eq 127 ]
}
