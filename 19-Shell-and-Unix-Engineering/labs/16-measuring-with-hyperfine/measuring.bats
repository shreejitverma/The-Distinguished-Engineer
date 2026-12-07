#!/usr/bin/env bats
# Tests for the hyperfine lab: what a benchmarking tool measures, how it corrects for a shell, and how it decides.
# The harness is native C; bench.sh models hyperfine's loop in POSIX sh and runs under the shell under test.
# shellcheck disable=SC2016 # single-quoted code in these tests is meant for the shell under test, not for bash

setup() {
  load ../lib/lab
  BENCH="$BATS_TEST_DIRNAME/bench.sh"
  export TMPDIR="$BATS_TEST_TMPDIR"
  run_lab "$BENCH" build "$BATS_TEST_DIRNAME/bench_harness.c" "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  H=$output
  [ -x "$H" ]
}

# kv LINE KEY: print the value of KEY in a line of key=value words.
kv() {
  local word
  for word in $1; do
    case $word in
      "$2="*)
        printf '%s\n' "${word#*=}"
        return 0
        ;;
      *) ;;
    esac
  done
  return 1
}

# hrun ARGS...: run the native harness through the shell under test.
hrun() {
  run_lab_c '"$@"' hrun "$H" "$@"
}

# bench ARGS...: run bench.sh under the shell under test.
bench() {
  run_lab "$BENCH" "$@"
}

# num_cmp A OP B: compare two decimal numbers with awk (OP is lt, le, gt or ge).
num_cmp() {
  awk -v a="$1" -v op="$2" -v b="$3" 'BEGIN {
    if (op == "lt") exit !(a < b)
    if (op == "le") exit !(a <= b)
    if (op == "gt") exit !(a > b)
    if (op == "ge") exit !(a >= b)
    exit 2
  }'
}

@test "wall clock covers a sleep that costs no CPU time" {
  hrun run -- /bin/sleep 1
  [ "$status" -eq 0 ]
  wall=$(kv "$output" wall_ns)
  user=$(kv "$output" user_us)
  sys=$(kv "$output" sys_us)
  [ "$wall" -ge 1000000000 ]
  [ "$wall" -lt 3000000000 ]
  [ $((user + sys)) -lt 200000 ]
}

@test "a CPU-bound child reports at least the CPU time it burned" {
  hrun run -- "$H" busy 200
  [ "$status" -eq 0 ]
  wall=$(kv "$output" wall_ns)
  user=$(kv "$output" user_us)
  sys=$(kv "$output" sys_us)
  [ $((user + sys)) -ge 190000 ]
  [ "$wall" -ge 190000000 ]
}

@test "wait4 charges a waited-for grandchild to the child, an unwaited one to nobody" {
  # the shell waits for busy, so its rusage includes the 200 ms
  hrun run -- /bin/sh -c '"$1" busy 200' sh "$H"
  [ "$status" -eq 0 ]
  user=$(kv "$output" user_us)
  sys=$(kv "$output" sys_us)
  [ $((user + sys)) -ge 190000 ]

  # the shell exits at once and leaves busy running in the background: the benchmark ends first
  marker="$BATS_TEST_TMPDIR/done"
  hrun run -- /bin/sh -c '( "$1" busy 300; : >"$2" ) &' sh "$H" "$marker"
  [ "$status" -eq 0 ]
  user=$(kv "$output" user_us)
  sys=$(kv "$output" sys_us)
  wall=$(kv "$output" wall_ns)
  [ $((user + sys)) -lt 150000 ]
  [ "$wall" -lt 250000000 ]
  lab_poll 10 test -e "$marker"
}

@test "peak RSS is normalized to bytes and includes a waited-for grandchild" {
  hrun run -- "$H" alloc 64
  [ "$status" -eq 0 ]
  rss=$(kv "$output" maxrss_bytes)
  [ "$rss" -ge 67108864 ]
  [ "$rss" -lt 536870912 ]
  hrun run -- /bin/sh -c '"$1" alloc 64' sh "$H"
  [ "$status" -eq 0 ]
  rss=$(kv "$output" maxrss_bytes)
  [ "$rss" -ge 67108864 ]
  [ "$rss" -lt 536870912 ]
}

@test "exit status and fatal signal are told apart" {
  hrun run -- /bin/sh -c 'exit 3'
  exit_code=$(kv "$output" exit)
  [ "$exit_code" = 3 ]
  sig=$(kv "$output" sig)
  [ "$sig" = 0 ]
  hrun run -- /bin/sh -c 'kill -TERM $$'
  exit_code=$(kv "$output" exit)
  [ "$exit_code" = -1 ]
  sig=$(kv "$output" sig)
  [ "$sig" = 15 ]
}

@test "a command that cannot be exec'd is a spawn error, not exit status 127" {
  hrun run -- /nonexistent/bench_no_such_program
  [ "$output" = "spawn_errno=2" ]
  # a name that exists only as a shell function is invisible without a shell
  hrun run -- bench_no_such_function
  [ "$output" = "spawn_errno=2" ]
  lab_shell_words
  hrun run -- "${LAB_SHELL_WORDS[@]}" -c 'bench_no_such_function() { :; }; bench_no_such_function'
  exit_code=$(kv "$output" exit)
  [ "$exit_code" = 0 ]
}

@test "direct spawn passes metacharacters literally and a shell expands them" {
  hrun run -o "$BATS_TEST_TMPDIR/raw" -- "$H" args '$HOME' '~' '*'
  [ "$status" -eq 0 ]
  raw_args=$(cat "$BATS_TEST_TMPDIR/raw")
  [ "$raw_args" = "$(printf '%s\n%s\n%s' '$HOME' '~' '*')" ]
  lab_shell_words
  hrun run -o "$BATS_TEST_TMPDIR/expanded" -- "${LAB_SHELL_WORDS[@]}" -c '"$1" args $HOME ~' bench "$H"
  [ "$status" -eq 0 ]
  expanded_args=$(cat "$BATS_TEST_TMPDIR/expanded")
  [ "$expanded_args" = "$(printf '%s\n%s' "$HOME" "$HOME")" ]
}

@test "output goes to /dev/null by default, so a program can detect it; a pipe or file defeats that" {
  hrun run -- "$H" stdout-kind
  exit_code=$(kv "$output" exit)
  [ "$exit_code" = 10 ]
  hrun run -o pipe -- "$H" stdout-kind
  exit_code=$(kv "$output" exit)
  [ "$exit_code" = 11 ]
  hrun run -o "$BATS_TEST_TMPDIR/sink" -- "$H" stdout-kind
  exit_code=$(kv "$output" exit)
  [ "$exit_code" = 12 ]
}

@test "iteration tags and a random-length environment pad reach the benchmarked command" {
  hrun run -i warmup-3 -o "$BATS_TEST_TMPDIR/tag" -- "$H" getenv HYPERFINE_ITERATION
  tag=$(cat "$BATS_TEST_TMPDIR/tag")
  [ "$tag" = "warmup-3" ]
  lengths=''
  for _ in 1 2 3 4 5 6 7 8; do
    hrun run -o "$BATS_TEST_TMPDIR/pad" -- "$H" getenv HYPERFINE_RANDOMIZED_ENVIRONMENT_OFFSET
    pad=$(cat "$BATS_TEST_TMPDIR/pad")
    case $pad in
      *[!X]*) false ;;
      *) ;;
    esac
    [ "${#pad}" -lt 4096 ]
    lengths="$lengths"$'\n'"${#pad}"
  done
  distinct=$(awk 'NF && !seen[$0]++ { count++ } END { print count + 0 }' <<<"$lengths")
  [ "$distinct" -ge 2 ]
}

@test "stats: mean, sample standard deviation, median, MAD, and first-run outlier rule on every awk" {
  local a awks count=0
  local -a awk_command
  awks=$(lab_awks)
  while IFS= read -r a; do
    export AWK=$a
    read -r -a awk_command <<<"$a"
    run "${awk_command[@]}" 'BEGIN { print sqrt(4) }'
    if [ "$status" -ne 0 ]; then
      # Debian's BusyBox awk is built without the optional math library.
      [[ $output == *"Math support is not compiled in"* ]]
      math_status=$status
      run_lab "$BENCH" stats <<<$'1\n2'
      [ "$status" -eq "$math_status" ]
      [[ $output == *"Math support is not compiled in"* ]]
      continue
    fi
    [ "$output" = 2 ]
    count=$((count + 1))
    # 1..5
    run_lab "$BENCH" stats <<<"$(printf '%s\n' 1 2 3 4 5)"
    [ "$output" = "n=5 mean=3.000000 stddev=1.581139 median=3.000000 min=1.000000 max=5.000000 mad=1.000000 first_score=-2 first_outlier=no" ]
    # the sample from hyperfine's own outlier test: a slow first run
    run_lab "$BENCH" stats <<<"$(printf '%s\n' 0.5 0.30 0.29 0.31 0.30)"
    [ "$output" = "n=5 mean=0.340000 stddev=0.089722 median=0.300000 min=0.290000 max=0.500000 mad=0.010000 first_score=20 first_outlier=yes" ]
    # the same slow value in the middle is not a first-run outlier
    run_lab "$BENCH" stats <<<"$(printf '%s\n' 0.30 0.5 0.29 0.31 0.30)"
    first_outlier=$(kv "$output" first_outlier)
    [ "$first_outlier" = no ]
    # a fast first run has a negative score, which hyperfine does not warn about
    run_lab "$BENCH" stats <<<"$(printf '%s\n' 0.01 0.30 0.29 0.31 0.30)"
    first_outlier=$(kv "$output" first_outlier)
    [ "$first_outlier" = no ]
    # MAD of zero is replaced by machine epsilon, so one different value is an outlier
    run_lab "$BENCH" stats <<<"$(printf '%s\n' 100 10 10 10 10 10 10 10)"
    first_outlier=$(kv "$output" first_outlier)
    [ "$first_outlier" = yes ]
    mad=$(kv "$output" mad)
    [ "$mad" = 0.000000 ]
    run_lab "$BENCH" stats <<<"$(printf '%s\n' 10 10 10 10 10 10 10 100)"
    first_outlier=$(kv "$output" first_outlier)
    [ "$first_outlier" = no ]
  done <<<"$awks"
  unset AWK
  [ "$count" -ge 1 ]
}

@test "plan: runs = max(min, floor(3 s / first run)), capped by max" {
  bench plan 0.5 0 10 none
  [ "$output" = "runs=10" ]
  bench plan 0.25 0 10 none
  [ "$output" = "runs=12" ]
  bench plan 0.1 0 10 none
  [ "$output" = "runs=30" ]
  bench plan 1 0 10 none
  [ "$output" = "runs=10" ]
  bench plan 0.25 0 20 none
  [ "$output" = "runs=20" ]
  bench plan 0.25 0 10 8
  [ "$output" = "runs=8" ]
  bench plan 0.25 0.25 2 none
  [ "$output" = "runs=6" ]
  bench plan 0 0 10 7
  [ "$output" = "runs=7" ]
}

@test "correct: the shell startup time is subtracted and clamped at zero" {
  bench correct 0.007 0.005
  [ "$output" = "0.002000" ]
  bench correct 0.002 0.005
  [ "$output" = "0.000000" ]
}

@test "lifecycle order: setup, prepare-run-conclude for every warmup and run, cleanup" {
  log="$BATS_TEST_TMPDIR/log"
  : >"$log"
  bench run --harness "$H" --shell "${LAB_SHELL:-sh}" --warmup 2 --runs 3 \
    --setup "echo S >>\"$log\"" --prepare "echo P >>\"$log\"" --conclude "echo K >>\"$log\"" \
    --cleanup "echo Z >>\"$log\"" -- "echo C >>\"$log\""
  [ "$status" -eq 0 ]
  runs=$(kv "$output" runs)
  [ "$runs" = 3 ]
  sequence=$(tr '\n' ' ' <"$log")
  [ "$sequence" = "S P C K P C K P C K P C K P C K Z " ]
}

@test "an unwarmed first run is the outlier, a warmup removes it, and prepare keeps every run cold" {
  export WARM_MARKER="$BATS_TEST_TMPDIR/marker"
  # Exercise the bench lifecycle with a harness that reports a fixed cost from the command.
  harness="$BATS_TEST_TMPDIR/fixed-harness"
  cmd="$BATS_TEST_TMPDIR/marker-command"
  cat >"$harness" <<'EOF'
#!/bin/sh
[ "$1" = run ] && [ "$2" = -i ] && [ "$4" = -- ] || exit 2
shift 4
cost=$("$@") || exit 2
printf 'wall_ns=%s exit=0 sig=0\n' "$cost"
EOF
  cat >"$cmd" <<'EOF'
#!/bin/sh
if [ -e "$WARM_MARKER" ]; then
  printf '%s\n' 100000000
else
  : >"$WARM_MARKER" || exit 2
  printf '%s\n' 1000000000
fi
EOF
  chmod +x "$harness" "$cmd"
  bench run --harness "$harness" --runs 4 -- "$cmd"
  [ "$status" -eq 0 ]
  first_outlier=$(kv "$output" first_outlier)
  [ "$first_outlier" = yes ]
  max_time=$(kv "$output" max)
  [ "$max_time" = 1.000000 ]

  rm -f "$WARM_MARKER"
  bench run --harness "$harness" --warmup 1 --runs 4 -- "$cmd"
  [ "$status" -eq 0 ]
  first_outlier=$(kv "$output" first_outlier)
  [ "$first_outlier" = no ]
  max_time=$(kv "$output" max)
  [ "$max_time" = 0.100000 ]

  rm -f "$WARM_MARKER"
  bench run --harness "$harness" --runs 3 --prepare 'rm -f "$WARM_MARKER"' -- "$cmd"
  [ "$status" -eq 0 ]
  min_time=$(kv "$output" min)
  [ "$min_time" = 1.000000 ]
}

@test "shell calibration: the empty-shell mean is subtracted from every run" {
  bench run --harness "$H" --shell "${LAB_SHELL:-sh}" --runs 3 -- /bin/sleep 1
  [ "$status" -eq 0 ]
  overhead=$(kv "$output" overhead_s)
  num_cmp "$overhead" gt 0
  num_cmp "$overhead" lt 0.5
  raw_mean=$(kv "$output" raw_mean_s)
  corrected_mean=$(kv "$output" mean)
  num_cmp "$raw_mean" gt "$corrected_mean"
  num_cmp "$corrected_mean" ge 0.9
  num_cmp "$corrected_mean" lt 1.9
}

@test "run count end to end: the 3 s target, the minimum, and the cap" {
  bench run --harness "$H" --min-runs 2 -- /bin/sleep 1
  [ "$status" -eq 0 ]
  runs=$(kv "$output" runs)
  [ "$runs" = 2 ]
  bench run --harness "$H" --min-runs 2 --max-runs 5 -- "$H" args x
  [ "$status" -eq 0 ]
  runs=$(kv "$output" runs)
  [ "$runs" = 5 ]
}

@test "a non-zero exit aborts the benchmark and names the command and iteration" {
  bench run --harness "$H" --runs 2 -- /bin/sh -c 'exit 3'
  [ "$status" -eq 2 ]
  [[ $output == *"non-zero exit code 3"* ]]
  [[ $output == *"iteration 0"* ]]
}

@test "whether the shell execs its last command in place decides what a calibration can subtract" {
  run_lab_c ':; "$1" pid-is "$$"' bench "$H"
  local want=''
  case $(lab_shell_family) in
    bash)
      case $(lab_shell_version) in
        3.* | 4.* | 5.0*) want=fork ;;
        5.* | 6.*) want="exec" ;;
        *) false ;;
      esac
      ;;
    zsh | zsh-sh | ksh93 | yash | busybox) want="exec" ;;
    mksh | posh) want=fork ;;
    dash) want=either ;;
    *) false ;;
  esac
  case $want in
    exec) [ "$status" -eq 0 ] ;;
    fork) [ "$status" -eq 1 ] ;;
    either) [ "$status" -eq 0 ] || [ "$status" -eq 1 ] ;;
    *) false ;;
  esac
}
