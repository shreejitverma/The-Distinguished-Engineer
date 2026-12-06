#!/bin/sh
# wait-for.sh - retry a check command until it succeeds or a deadline passes.
#
# usage: wait-for.sh [-t SECONDS] [-i SECONDS] [-m SECONDS] [-b] [-j] [-q] [-S N] -- CHECK [ARG...]
#   -t  total budget in seconds (default 30)
#   -i  base delay between attempts in seconds (default 1)
#   -m  cap for the delay when -b is given (default 30)
#   -b  exponential backoff: the delay doubles on every failed attempt, up to -m
#   -j  full jitter: sleep a random whole number of seconds in [0, delay]
#   -q  no progress messages
#   -S  print the first N delays and exit (a dry run of the schedule; CHECK is not needed)
# exit: 0 ready, 124 timed out (the status timeout(1) uses), 2 usage error,
#       130 or 143 when interrupted or terminated while waiting.
# Sourcing with WAIT_FOR_LIB=1 defines wait_for_main without running it.

wait_for_usage() {
  echo 'usage: wait-for.sh [-t S] [-i S] [-m S] [-b] [-j] [-q] [-S N] -- CHECK [ARG...]' >&2
}

wait_for_log() {
  [ "$wf_quiet" = 1 ] || echo "wait-for: $*" >&2
}

# wait_for_delay ATTEMPT SEED: print the delay in seconds after failed attempt ATTEMPT (1-based).
wait_for_delay() {
  wf_d=$wf_interval
  if [ "$wf_backoff" = 1 ]; then
    wf_i=1
    while [ "$wf_i" -lt "$1" ] && [ "$wf_d" -lt "$wf_cap" ]; do
      wf_d=$((wf_d * 2))
      wf_i=$((wf_i + 1))
    done
    [ "$wf_d" -le "$wf_cap" ] || wf_d=$wf_cap
  fi
  if [ "$wf_jitter" = 1 ]; then
    # POSIX awk: srand(expr) seeds rand(); the seed must be within 0..2147483647.
    wf_d=$(awk -v d="$wf_d" -v s="$2" 'BEGIN { srand(s); printf "%d\n", rand() * (d + 1) }')
  fi
  printf '%s\n' "$wf_d"
}

# wait_for_seed ATTEMPT [PID]: a seed that differs per process and per attempt, so that clients
# started in the same second do not draw the same jitter. PID defaults to this shell's $$.
# awk does the sum in double precision: mksh's arithmetic is 32-bit signed, so in the shell the
# epoch second plus a PID above about 44000 times 7919 wraps negative, and a negative seed makes
# some awks (Debian 13's mawk on arm64) draw one value for every attempt.
wait_for_seed() {
  wf_now=$(date +%s)
  awk -v now="$wf_now" -v pid="${2:-$$}" -v n="$1" 'BEGIN { printf "%d\n", (now + pid * 7919 + n * 104729) % 2147483647 }'
}

wait_for_stop() {
  [ -z "$wf_sleeper" ] || kill "$wf_sleeper" 2>/dev/null
  exit "$1"
}

wait_for_main() {
  wf_total=30 wf_interval=1 wf_cap=30 wf_backoff=0 wf_jitter=0 wf_quiet=0 wf_dry=-1 wf_sleeper=
  while [ "$#" -gt 0 ]; do
    case $1 in
      -t | -i | -m | -S)
        [ "$#" -ge 2 ] || {
          wait_for_usage
          return 2
        }
        case $2 in
          '' | *[!0-9]*)
            wait_for_usage
            return 2
            ;;
          *) ;;
        esac
        case $1 in
          -t) wf_total=$2 ;;
          -i) wf_interval=$2 ;;
          -m) wf_cap=$2 ;;
          *) wf_dry=$2 ;;
        esac
        shift 2
        ;;
      -b)
        wf_backoff=1
        shift
        ;;
      -j)
        wf_jitter=1
        shift
        ;;
      -q)
        wf_quiet=1
        shift
        ;;
      --)
        shift
        break
        ;;
      *)
        wait_for_usage
        return 2
        ;;
    esac
  done

  if [ "$wf_dry" -ge 0 ]; then
    wf_n=1
    wf_out=
    while [ "$wf_n" -le "$wf_dry" ]; do
      wf_seed=$(wait_for_seed "$wf_n")
      wf_out="$wf_out $(wait_for_delay "$wf_n" "$wf_seed")"
      wf_n=$((wf_n + 1))
    done
    printf '%s\n' "${wf_out# }"
    return 0
  fi

  if [ "$#" -eq 0 ]; then
    wait_for_usage
    return 2
  fi

  trap 'wait_for_stop 143' TERM
  trap 'wait_for_stop 130' INT
  wf_start=$(date +%s)
  wf_deadline=$((wf_start + wf_total))
  wf_attempt=0
  while :; do
    wf_attempt=$((wf_attempt + 1))
    if "$@" </dev/null >/dev/null 2>&1; then
      wf_now=$(date +%s)
      wait_for_log "ready after $((wf_now - wf_start))s and $wf_attempt attempt(s)"
      return 0
    else
      wf_status=$?
    fi
    wf_now=$(date +%s)
    wf_left=$((wf_deadline - wf_now))
    if [ "$wf_left" -le 0 ]; then
      wait_for_log "timed out after ${wf_total}s and $wf_attempt attempt(s), last status $wf_status"
      return 124
    fi
    wf_seed=$(wait_for_seed "$wf_attempt")
    wf_pause=$(wait_for_delay "$wf_attempt" "$wf_seed")
    [ "$wf_pause" -le "$wf_left" ] || wf_pause=$wf_left
    wait_for_log "attempt $wf_attempt failed (status $wf_status), retrying in ${wf_pause}s"
    if [ "$wf_pause" -gt 0 ]; then
      # A background sleep plus wait: a trapped signal ends wait at once (POSIX.1-2024 XCU 2.12),
      # where a foreground sleep would defer the trap until the sleep finishes.
      sleep "$wf_pause" &
      wf_sleeper=$!
      wait "$wf_sleeper"
      wf_sleeper=
    fi
  done
}

if [ -z "${WAIT_FOR_LIB-}" ]; then
  wait_for_main "$@"
  exit "$?"
fi
