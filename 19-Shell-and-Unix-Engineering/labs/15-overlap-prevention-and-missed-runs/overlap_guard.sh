#!/bin/sh
# shellcheck shell=sh
# overlap_guard.sh: mutual exclusion and missed-run coalescing with POSIX sh primitives only.
#
#   mkdir      LOCKDIR CMD...   run CMD under an mkdir lock; exit 75 and print LOCKED if held
#   noclobber  LOCKFILE CMD...  the same with a set -C (O_CREAT|O_EXCL) lock file
#   coalesce   LOCKDIR PENDING COUNTER CMD...
#                               run CMD once per drain pass; a trigger that finds the lock
#                               held only marks PENDING and exits 0
#   stale      LOCKFILE         reclaim a PID lock file whose process is dead (demonstration
#                               only: the reclaim is not atomic)
#   anacron    STAMP TODAY PERIOD
#                               model of anacron's day-delta rule: print RUN or SKIP and the
#                               delta in days; STAMP and TODAY are YYYYMMDD, PERIOD is days
set -eu

usage() {
  printf 'Usage: %s <mkdir|noclobber|coalesce|stale|anacron> args...\n' "$0" >&2
  exit 1
}

# day_number YYYYMMDD: days since 1970-01-01 in the proleptic Gregorian calendar, for years
# 1971 and later (the shifted year must stay non-negative so that / truncation is a floor).
# One leading zero is stripped from the month and the day, because `08` is not a valid
# octal constant in POSIX arithmetic.
day_number() {
  dn_y=${1%????}
  dn_md=${1#????}
  dn_m=${dn_md%??}
  dn_d=${dn_md#??}
  dn_m=${dn_m#0}
  dn_d=${dn_d#0}
  if [ "$dn_m" -le 2 ]; then
    dn_y=$((dn_y - 1))
    dn_mp=$((dn_m + 9))
  else
    dn_mp=$((dn_m - 3))
  fi
  dn_era=$((dn_y / 400))
  dn_yoe=$((dn_y - dn_era * 400))
  dn_doy=$(((153 * dn_mp + 2) / 5 + dn_d - 1))
  dn_doe=$((dn_yoe * 365 + dn_yoe / 4 - dn_yoe / 100 + dn_doy))
  printf '%d\n' $((dn_era * 146097 + dn_doe - 719468))
}

# stamp_year YYYYMMDD: print the year of an eight-digit stamp, or 0 for a malformed stamp.
stamp_year() {
  case $1 in
    [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]) printf '%s\n' "${1%????}" ;;
    *) printf '0\n' ;;
  esac
}

# A signal trap that returns lets the script carry on, so each one turns the signal into an
# exit with the conventional 128+N status; the EXIT trap then runs the cleanup exactly once.
# POSIX 2.12: a trap is not run until a foreground command has finished, so the lock is
# held for as long as the wrapped command runs.
# Each release returns the status it was entered with: when exit runs inside a signal trap, mksh R59
# makes the EXIT trap's last status the script's status, so a cleanup ending in success would turn
# exit 143 into 0 (measured in both matrix images); the other shells ignore the EXIT trap's status.
release_dir() {
  rc=$?
  rmdir "$lockdir" 2>/dev/null || true
  return "$rc"
}

release_file() {
  rc=$?
  rm -f "$lockfile" 2>/dev/null || true
  return "$rc"
}

exit_on_signals() {
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
}

[ "$#" -ge 2 ] || usage

mode="$1"

case "$mode" in
  mkdir)
    [ "$#" -ge 3 ] || usage
    lockdir="$2"
    shift 2
    if mkdir "$lockdir" 2>/dev/null; then
      trap release_dir EXIT
      exit_on_signals
      "$@"
    else
      printf 'LOCKED\n' >&2
      exit 75
    fi
    ;;

  noclobber)
    [ "$#" -ge 3 ] || usage
    lockfile="$2"
    shift 2
    if (
      set -C
      printf '%s\n' "$$" >"$lockfile"
    ) 2>/dev/null; then
      trap release_file EXIT
      exit_on_signals
      "$@"
    else
      printf 'LOCKED\n' >&2
      exit 75
    fi
    ;;

  coalesce)
    [ "$#" -ge 5 ] || usage
    lockdir="$2"
    pending_file="$3"
    counter_file="$4"
    shift 4
    # Record the trigger BEFORE trying for the lock. A trigger that loses the race
    # is then always seen by the holder, either in its drain loop or in the re-check
    # after it releases the lock; marking pending after a failed lock attempt would
    # lose a trigger that lands between the holder's last check and its release.
    : >"$pending_file"
    acquired=0
    while mkdir "$lockdir" 2>/dev/null; do
      acquired=1
      trap release_dir EXIT
      exit_on_signals
      # rm without -f fails when the flag is already gone, so exactly one pass
      # consumes each batch of triggers.
      while rm "$pending_file" 2>/dev/null; do
        count=0
        if [ -f "$counter_file" ]; then
          read -r count <"$counter_file" 2>/dev/null || count=0
        fi
        count=$((count + 1))
        printf '%d\n' "$count" >"$counter_file"
        "$@"
      done
      # Release first, then re-check: a trigger that saw the lock held before the
      # release has already set the flag, so the re-check cannot miss it.
      release_dir
      trap - EXIT
      [ -f "$pending_file" ] || break
    done
    if [ "$acquired" -eq 0 ]; then
      printf 'COALESCED_TRIGGER\n'
      exit 0
    fi
    count=0
    if [ -f "$counter_file" ]; then
      read -r count <"$counter_file"
    fi
    printf 'RUNS_DONE: %d\n' "$count"
    ;;

  stale)
    [ "$#" -eq 2 ] || usage
    lockfile="$2"
    if [ -f "$lockfile" ]; then
      old_pid=""
      read -r old_pid <"$lockfile" 2>/dev/null || old_pid=""
      # kill -0 fails for a live process owned by another user (EPERM) as well as
      # for a dead one, so this test can misreport a live holder as stale.
      if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
        printf 'ACTIVE_PID: %s\n' "$old_pid" >&2
        exit 75
      else
        printf 'STALE_PID: %s\n' "$old_pid"
        rm -f "$lockfile"
      fi
    fi
    if (
      set -C
      printf '%s\n' "$$" >"$lockfile"
    ) 2>/dev/null; then
      printf 'ACQUIRED: %s\n' "$$"
      rm -f "$lockfile"
    else
      printf 'LOCKED\n' >&2
      exit 75
    fi
    ;;

  anacron)
    [ "$#" -eq 4 ] || usage
    period="$4"
    today_year=$(stamp_year "$3")
    [ "$today_year" -ge 1971 ] || usage
    today_n=$(day_number "$3")
    # Anacron reads 8 bytes; a stamp that is not a valid date counts as "never ran".
    stamp_year=$(stamp_year "$2")
    if [ "$stamp_year" -ge 1971 ]; then
      delta=$((today_n - $(day_number "$2")))
      # A negative delta is read as clock skew and the job runs again.
      if [ "$delta" -ge 0 ] && [ "$delta" -lt "$period" ]; then
        printf 'SKIP delta=%d\n' "$delta"
      else
        printf 'RUN delta=%d\n' "$delta"
      fi
    else
      printf 'RUN delta=none\n'
    fi
    ;;

  *)
    usage
    ;;
esac
