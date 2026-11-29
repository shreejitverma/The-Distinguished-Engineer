#!/bin/sh
# perf-wrap: run `perf record` with the defaults an incident wants: a prime-ish low rate, frame-pointer
# call graphs, an explicit output file, `--` before the target command, and a refusal to silently
# throttle (--strict-freq). An unprivileged caller under paranoid > 1 gets --all-user and --user-callchains
# so perf asks for neither kernel samples nor kernel call chains: perf_allow_kernel() in
# kernel/events/core.c refuses both, the call-chain case since Linux 7.3 (commit a4573a3838ae).
# Usage: perf-wrap.sh [-n] [-F HZ] [-g fp|dwarf] [-o FILE] -- COMMAND [ARG...]
#   -n  print the perf command line instead of running it
# Environment (for tests and odd hosts): PERF_BIN (default perf), PERF_PARANOID_FILE, PERF_MAX_RATE_FILE,
# PERF_WRAP_EUID.
# Exit: the status of perf, or 2 usage error, 3 no perf_event support, 4 rate above the sysctl limit,
# 127 perf not installed.
dryrun=0
hz=99
graph=fp
out=perf.data
while getopts nF:g:o: opt; do
  case $opt in
    n) dryrun=1 ;;
    F) hz=$OPTARG ;;
    g) graph=$OPTARG ;;
    o) out=$OPTARG ;;
    *)
      printf 'usage: perf-wrap.sh [-n] [-F HZ] [-g fp|dwarf] [-o FILE] -- COMMAND [ARG...]\n' >&2
      exit 2
      ;;
  esac
done
shift $((OPTIND - 1))
if [ "$#" -eq 0 ]; then
  printf 'perf-wrap: no command given\n' >&2
  exit 2
fi
case $hz in
  '' | *[!0-9]* | 0)
    printf 'perf-wrap: -F needs a positive integer\n' >&2
    exit 2
    ;;
  *) ;;
esac
case $graph in
  fp | dwarf) ;;
  *)
    printf 'perf-wrap: -g must be fp or dwarf\n' >&2
    exit 2
    ;;
esac

paranoid_file=${PERF_PARANOID_FILE:-/proc/sys/kernel/perf_event_paranoid}
rate_file=${PERF_MAX_RATE_FILE:-/proc/sys/kernel/perf_event_max_sample_rate}
euid=${PERF_WRAP_EUID:-$(id -u)}

if [ ! -r "$paranoid_file" ]; then
  printf 'perf-wrap: %s is missing: no perf_event support here\n' "$paranoid_file" >&2
  exit 3
fi
paranoid=$(cat "$paranoid_file")
if [ -r "$rate_file" ]; then
  max_rate=$(cat "$rate_file")
  if [ "$hz" -gt "$max_rate" ]; then
    printf 'perf-wrap: %s Hz is above kernel.perf_event_max_sample_rate (%s)\n' "$hz" "$max_rate" >&2
    exit 4
  fi
fi

user_only=0
if [ "$euid" -ne 0 ] && [ "$paranoid" -gt 1 ]; then
  user_only=1
fi

if [ "$dryrun" -eq 1 ]; then
  extra=
  if [ "$user_only" -eq 1 ]; then
    extra='--all-user --user-callchains '
  fi
  printf 'perf record -F %s --call-graph %s --strict-freq -o %s %s-- %s\n' \
    "$hz" "$graph" "$out" "$extra" "$*"
  exit 0
fi

perf_bin=${PERF_BIN:-perf}
if ! command -v "$perf_bin" >/dev/null 2>&1; then
  printf 'perf-wrap: %s is not installed\n' "$perf_bin" >&2
  exit 127
fi
if [ "$user_only" -eq 1 ]; then
  exec "$perf_bin" record -F "$hz" --call-graph "$graph" --strict-freq -o "$out" \
    --all-user --user-callchains -- "$@"
fi
exec "$perf_bin" record -F "$hz" --call-graph "$graph" --strict-freq -o "$out" -- "$@"
