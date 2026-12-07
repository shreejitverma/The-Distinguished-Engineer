#!/bin/sh
# bench.sh: the measurement driver for the shell versus awk versus C comparison.
# Usage:
#   bench.sh breakeven DELTA_NS SHELL_PS TOOL_PS
#       Smallest iteration count N at which a tool that costs DELTA_NS more to start but
#       TOOL_PS less per iteration (picoseconds) beats the shell loop; "never" if it is not
#       cheaper per iteration, 0 if it does not start slower.
#   bench.sh perit TIMEIT RUNS N CMD [ARG...]
#       Marginal cost in picoseconds per iteration: (min CPU time of CMD N - min CPU time of CMD 0) / N,
#       so the interpreter startup cost cancels. TIMEIT is the compiled timeit program; RUNS pairs of
#       CMD 0 and CMD N alternate, two runs each. CPU time (user plus system of CMD and the children
#       it waited for) is used because it does not grow while CMD waits for a busy CPU.
#   bench.sh report DIR
#       Print every measurement as key=value lines. DIR holds the compiled timeit, noop and lcg_c; the lab scripts
#       are looked up next to bench.sh. The shell loops run under $BENCH_SHELL (words split on spaces; default sh).
#       Per-iteration and startup figures are CPU time; the posix_spawn line also shows wall time.
set -u

# field KEY LINE: print the value of KEY=value in a timeit output line.
# Literal patterns avoid ${2#*"$1"=}, which posh 0.14.1 fails to match.
field() {
  case $1 in
    runs) v=${2#*runs=} ;;
    min_ns) v=${2#*min_ns=} ;;
    median_ns) v=${2#*median_ns=} ;;
    min_cpu_ns) v=${2#*min_cpu_ns=} ;;
    *) exit 1 ;;
  esac
  printf '%s\n' "${v%% *}"
}

mode=${1:?usage: bench.sh breakeven|perit|report ...}
shift
case $mode in
  breakeven)
    [ "$#" -eq 3 ] || {
      echo "usage: bench.sh breakeven DELTA_NS SHELL_PS TOOL_PS" >&2
      exit 1
    }
    awk -v delta="$1" -v sh="$2" -v tool="$3" 'BEGIN {
      d = sh - tool
      if (d <= 0) { print "never"; exit }
      if (delta <= 0) { print 0; exit }
      n = delta * 1000 / d
      r = int(n)
      if (r < n) r++
      printf "%.0f\n", r
    }'
    ;;
  perit)
    [ "$#" -ge 4 ] || {
      echo "usage: bench.sh perit TIMEIT RUNS N CMD [ARG...]" >&2
      exit 1
    }
    timeit=$1 runs=$2 n=$3
    shift 3
    case $runs in
      '' | 0 | *[!0-9]*) exit 1 ;;
      *) ;;
    esac
    # Interleave N=0 and N pairs so a transient scheduler stall cannot hit only one side.
    m0='' m1='' i=0
    while [ "$i" -lt "$runs" ]; do
      t0=$("$timeit" -n 2 -- ${1+"$@"} 0) || exit 1
      t1=$("$timeit" -n 2 -- ${1+"$@"} "$n") || exit 1
      s0=$(field min_cpu_ns "$t0")
      s1=$(field min_cpu_ns "$t1")
      if [ -z "$m0" ] || [ "$s0" -lt "$m0" ]; then m0=$s0; fi
      if [ -z "$m1" ] || [ "$s1" -lt "$m1" ]; then m1=$s1; fi
      i=$((i + 1))
    done
    awk -v a="$m0" -v b="$m1" -v n="$n" 'BEGIN { d = b - a; if (d < 0) d = 0; printf "%.0f\n", d * 1000 / n }'
    ;;
  report)
    dir=${1:?usage: bench.sh report DIR}
    shell=${BENCH_SHELL:-sh}
    case $0 in
      */*) here=${0%/*} ;;
      *) here=. ;;
    esac
    timeit=$dir/timeit
    case $(awk -W version 2>&1 </dev/null) in
      *BusyBox*) awk_n=50000 ;;
      *) awk_n=400000 ;;
    esac
    # shellcheck disable=SC2086,SC2248 # BENCH_SHELL is a command plus optional arguments split on spaces
    {
      c_ps=$($shell "$0" perit "$timeit" 4 6000000 "$dir/lcg_c") || exit 1
      awk_ps=$($shell "$0" perit "$timeit" 4 "$awk_n" awk -f "$here/lcg.awk") || exit 1
      sh_ps=$($shell "$0" perit "$timeit" 4 5000 $shell "$here/lcg.sh") || exit 1
      spawn=$("$timeit" -n 40 -- "$dir/noop") || exit 1
      loop_ps=$($shell "$0" perit "$timeit" 3 40 $shell "$here/spawn_loop.sh" "$dir/noop") || exit 1
      awk_start=$("$timeit" -n 20 -- awk 'BEGIN { exit }') || exit 1
      sh_start=$("$timeit" -n 20 -- $shell -c :) || exit 1
    }
    awk_min=$(field min_cpu_ns "$awk_start")
    sh_min=$(field min_cpu_ns "$sh_start")
    spawn_cpu=$(field min_cpu_ns "$spawn")
    spawn_min=$(field min_ns "$spawn")
    spawn_median=$(field median_ns "$spawn")
    loop_ns=$(awk -v p="$loop_ps" 'BEGIN { printf "%.0f\n", p / 1000 }')
    delta=$(awk -v a="$awk_min" -v b="$sh_min" 'BEGIN { printf "%.0f\n", a - b }')
    breakeven=$($shell "$0" breakeven "$delta" "$sh_ps" "$awk_ps")
    echo "workload=lcg impl=c ps_per_iter=$c_ps"
    echo "workload=lcg impl=awk ps_per_iter=$awk_ps"
    echo "workload=lcg impl=sh ps_per_iter=$sh_ps"
    echo "workload=spawn impl=posix_spawn min_cpu_ns=$spawn_cpu min_ns=$spawn_min median_ns=$spawn_median"
    echo "workload=spawn impl=sh_loop ns_per_iter=$loop_ns"
    echo "workload=startup impl=awk min_cpu_ns=$awk_min"
    echo "workload=startup impl=sh min_cpu_ns=$sh_min"
    echo "workload=breakeven impl=awk_vs_sh iterations=$breakeven"
    ;;
  *)
    echo "bench.sh: unknown mode: $mode" >&2
    exit 1
    ;;
esac
