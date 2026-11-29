#!/bin/sh
# shellcheck shell=sh
# bench.sh: a small model of hyperfine's measurement loop, written to be run by every shell in the matrix.
#
#   bench.sh build SRC DIR            compile bench_harness.c into DIR, print the binary path
#   bench.sh stats                    read seconds, one per line; print summary statistics
#   bench.sh plan FIRST EXTRA MIN MAX print runs=N, hyperfine's run-count rule (MAX may be "none")
#   bench.sh correct RAW OVERHEAD     print max(0, RAW - OVERHEAD)
#   bench.sh run [options] -- ARG...  benchmark ARG... and print one summary line
#       --harness PATH  --shell WORDS  --warmup N  --runs N  --min-runs N  --max-runs N
#       --setup CMD  --prepare CMD  --conclude CMD  --cleanup CMD
#     Without --shell, ARG... is one argv executed directly; with it, ARG... joined by spaces is the
#     command line given to `WORDS -c`, and the mean of 50 runs of `WORDS -c ''` is subtracted from every run.
#
# Simplified model: the run count ignores the time spent in --prepare and --conclude.
if [ -n "${ZSH_VERSION-}" ]; then
  emulate sh
fi
set -u
AWK=${AWK:-awk}

die() {
  printf 'bench.sh: %s\n' "$*" >&2
  exit 2
}

# kv LINE KEY: print the value of KEY in a line of key=value words.
kv() {
  for w in $1; do
    case $w in
      "$2="*)
        printf '%s\n' "${w#*=}"
        return 0
        ;;
      *) ;;
    esac
  done
  return 1
}

# stats: summary of seconds on stdin, with hyperfine's sample standard deviation (n - 1),
# median, and the first run's modified Z-score (x - median) / MAD against 1.4826 * 10.
stats() {
  # shellcheck disable=SC2016,SC2086 # awk program text is single-quoted on purpose; AWK may be two words, as in "busybox awk"
  $AWK '
    function median(a, n,   b, i, j, t) {
      for (i = 1; i <= n; i++) b[i] = a[i]
      for (i = 2; i <= n; i++) {
        t = b[i]
        for (j = i - 1; j >= 1 && b[j] > t; j--) b[j + 1] = b[j]
        b[j + 1] = t
      }
      if (n % 2 == 0) return (b[n / 2] + b[n / 2 + 1]) / 2
      return b[(n + 1) / 2]
    }
    { x[NR] = $1 + 0 }
    END {
      n = NR
      if (n == 0) exit 2
      s = 0; mn = x[1]; mx = x[1]
      for (i = 1; i <= n; i++) { s += x[i]; if (x[i] < mn) mn = x[i]; if (x[i] > mx) mx = x[i] }
      mean = s / n
      sds = "none"
      if (n > 1) {
        ss = 0
        for (i = 1; i <= n; i++) { d = x[i] - mean; ss += d * d }
        sds = sprintf("%.6f", sqrt(ss / (n - 1)))
      }
      med = median(x, n)
      for (i = 1; i <= n; i++) dev[i] = (x[i] > med) ? x[i] - med : med - x[i]
      mad = median(dev, n)
      if (!(mad > 0)) mad = 2.220446049250313e-16
      score = (x[1] - med) / mad
      printf "n=%d mean=%.6f stddev=%s median=%.6f min=%.6f max=%.6f mad=%.6f first_score=%.6g first_outlier=%s\n",
        n, mean, sds, med, mn, mx, mad, score, (score > 14.826) ? "yes" : "no"
    }'
}

plan() {
  [ "$#" -eq 4 ] || die "plan needs FIRST EXTRA MIN MAX"
  # shellcheck disable=SC2016,SC2086 # awk program text is single-quoted on purpose; AWK may be two words, as in "busybox awk"
  $AWK -v first="$1" -v extra="$2" -v min="$3" -v max="$4" 'BEGIN {
    den = first + extra
    r = (den > 0) ? int(3 / den) : 1e18
    c = (r > min) ? r : min
    if (max != "none" && c > max) c = max
    printf "runs=%d\n", c
  }'
}

correct() {
  [ "$#" -eq 2 ] || die "correct needs RAW OVERHEAD"
  # shellcheck disable=SC2086 # AWK may be two words, as in "busybox awk"
  $AWK -v raw="$1" -v oh="$2" 'BEGIN { d = raw - oh; printf "%.6f\n", (d < 0) ? 0 : d }'
}

build() {
  [ "$#" -eq 2 ] || die "build needs SRC DIR"
  "${CC:-cc}" -O1 -Wall -Wextra -Werror -o "$2/bench_harness" "$1" || die "compile failed"
  printf '%s\n' "$2/bench_harness"
}

# measure TAG ARGV...: one harness run; abort the benchmark on spawn failure or a non-zero status.
measure() {
  tag=$1
  shift
  line=$("$H" run -i "$tag" -- "$@") || die "harness failed"
  err=$(kv "$line" spawn_errno) && die "Failed to run command '$*': errno $err"
  ex=$(kv "$line" exit)
  sg=$(kv "$line" sig)
  if [ "$ex" != 0 ]; then
    if [ "$sg" != 0 ]; then
      die "Command '$*' was terminated by signal $sg in iteration $tag"
    fi
    die "Command '$*' terminated with non-zero exit code $ex in iteration $tag"
  fi
  printf '%s\n' "$line"
}

# secs LINE: wall time of a harness line in seconds.
secs() {
  ns=$(kv "$1" wall_ns)
  # shellcheck disable=SC2086 # AWK may be two words, as in "busybox awk"
  $AWK -v ns="$ns" 'BEGIN { printf "%.9f\n", ns / 1e9 }'
}

# aux CMD TAG: run a lifecycle command (setup, prepare, conclude, cleanup) through a shell.
aux() {
  [ -n "$1" ] || return 0
  (
    if [ -n "$2" ]; then
      HYPERFINE_ITERATION=$2
      export HYPERFINE_ITERATION
    fi
    set -f
    # shellcheck disable=SC2086 # WORDS is a shell command line split on spaces by design
    set -- ${shell:-sh} -c "$1"
    "$@"
  ) || die "lifecycle command failed: $1"
}

run() {
  H=${BENCH_HARNESS-}
  shell=''
  warmup=0
  runs=''
  minruns=10
  maxruns=none
  setup='' prep='' concl='' cleanup=''
  while [ "$#" -gt 0 ]; do
    case $1 in
      --harness) H=$2 ;;
      --shell) shell=$2 ;;
      --warmup) warmup=$2 ;;
      --runs) runs=$2 ;;
      --min-runs) minruns=$2 ;;
      --max-runs) maxruns=$2 ;;
      --setup) setup=$2 ;;
      --prepare) prep=$2 ;;
      --conclude) concl=$2 ;;
      --cleanup) cleanup=$2 ;;
      --)
        shift
        break
        ;;
      *) die "unknown option $1" ;;
    esac
    shift 2
  done
  [ -x "$H" ] || die "no harness (use --harness)"
  [ "$#" -gt 0 ] || die "no command"
  if [ -n "$runs" ]; then
    minruns=$runs
    maxruns=$runs
  fi

  overhead=0
  if [ -n "$shell" ]; then
    cmdline=$*
    set -f
    # shellcheck disable=SC2086 # WORDS is a shell command line split on spaces by design
    set -- $shell -c "$cmdline"
    set +f
    # hyperfine measures `SHELL -c ''` 50 times and subtracts the mean of its wall time.
    sumfile=$(mktemp "${TMPDIR:-.}/bench.XXXXXX") || die "mktemp failed"
    i=0
    while [ "$i" -lt 50 ]; do
      set -f
      # shellcheck disable=SC2086 # WORDS is a shell command line split on spaces by design
      l=$("$H" run -- $shell -c '') || die "calibration failed"
      set +f
      secs "$l" >>"$sumfile"
      i=$((i + 1))
    done
    overhead=$(stats <"$sumfile" | while read -r first; do kv "$first" mean; done)
    rm -f "$sumfile"
  fi

  tmp=$(mktemp -d "${TMPDIR:-.}/bench.XXXXXX") || die "mktemp failed"
  aux "$setup" ''
  i=0
  while [ "$i" -lt "$warmup" ]; do
    aux "$prep" "warmup-$i"
    measure "warmup-$i" "$@" >/dev/null
    aux "$concl" "warmup-$i"
    i=$((i + 1))
  done

  # The first measured run doubles as the run-count estimate and is part of the sample.
  aux "$prep" 0
  line=$(measure 0 "$@") || exit 2
  aux "$concl" 0
  first=$(secs "$line")
  count=$(plan "$first" 0 "$minruns" "$maxruns")
  count=${count#runs=}
  printf '%s\n' "$first" >"$tmp/raw"
  i=1
  while [ "$i" -lt "$count" ]; do
    aux "$prep" "$i"
    line=$(measure "$i" "$@") || exit 2
    aux "$concl" "$i"
    secs "$line" >>"$tmp/raw"
    i=$((i + 1))
  done
  while read -r r; do
    correct "$r" "$overhead"
  done <"$tmp/raw" >"$tmp/corrected"
  aux "$cleanup" ''

  raw_mean=$(stats <"$tmp/raw" | while read -r l; do kv "$l" mean; done)
  summary=$(stats <"$tmp/corrected")
  rm -rf "$tmp"
  printf 'runs=%s overhead_s=%.6f raw_mean_s=%s %s\n' "$count" "$overhead" "$raw_mean" "$summary"
}

[ "$#" -gt 0 ] || die "usage: bench.sh build|stats|plan|correct|run ..."
mode=$1
shift
case $mode in
  build) build "$@" ;;
  stats) stats ;;
  plan) plan "$@" ;;
  correct) correct "$@" ;;
  run) run "$@" ;;
  *) die "unknown mode $mode" ;;
esac
