#!/bin/sh
# with-timeout: run a command under a deadline with only POSIX sh, kill, and sleep.
# Usage: with-timeout.sh [-k GRACE] SECONDS COMMAND [ARG...]
# Exit status: the command's own status if it ends in time; 124 if the deadline
# passed (SIGTERM was sent, then SIGKILL GRACE seconds later if it was still
# running); 125 on a usage error. Durations are whole seconds (POSIX sleep).
# Limits: it signals the command's PID only, never its descendants, and the
# watchdog is a sibling of the command, not its parent (see the note).

usage() {
  printf 'usage: with-timeout.sh [-k GRACE] SECONDS COMMAND [ARG...]\n' >&2
  exit 125
}

# The one option is parsed by hand: a wrapper must stop at its first operand, and posh's
# getopts is glibc getopt(3), which permutes and would take the "-c" of "sh -c" as an option.
grace=2
while [ "$#" -gt 0 ]; do
  case $1 in
    -k)
      [ "$#" -ge 2 ] || usage
      grace=$2
      shift 2
      ;;
    -k?*)
      grace=${1#-k}
      shift
      ;;
    --)
      shift
      break
      ;;
    -?*) usage ;;
    *) break ;;
  esac
done
[ "$#" -ge 2 ] || usage
secs=$1
shift
case $secs:$grace in
  *[!0-9:]* | :* | *:)
    printf 'with-timeout: durations must be whole seconds\n' >&2
    exit 125
    ;;
  *) ;;
esac

"$@" &
cmd=$!

# The watchdog. Its exit status reports whether it fired: 124 once it has sent
# SIGTERM, 0 if it was cancelled first. Its standard streams go to /dev/null so
# that its sleep never holds open a pipe the caller is reading, such as $(...).
# The redirection is inside the subshell: yash runs an async command that has a
# redirection in an extra subshell, so $! would name a process without the trap.
(
  exec </dev/null >/dev/null 2>&1
  rc=0
  sleeper=
  # shellcheck disable=SC2317,SC2329 # runs when the main shell cancels the watchdog
  trap 'kill "$sleeper" 2>/dev/null; exit "$rc"' TERM
  # nap N: sleep N seconds, one second at a time, and fail as soon as the command is gone.
  # The check does not rely on the TERM trap alone: mksh and posh can miss a TERM that arrives
  # just before their wait starts, and would then sleep out the whole deadline and report 124
  # for a command that finished at once (measured in about 1 run in 5 under load).
  nap() {
    n=0
    while [ "$n" -lt "$1" ]; do
      /bin/sleep 1 &
      sleeper=$!
      wait "$sleeper" || return 1
      kill -0 "$cmd" 2>/dev/null || return 1
      n=$((n + 1))
    done
  }
  nap "$secs" || exit "$rc"
  rc=124
  kill -TERM "$cmd" 2>/dev/null || exit "$rc"
  nap "$grace" || exit "$rc"
  kill -KILL "$cmd" 2>/dev/null
  exit "$rc"
) &
watchdog=$!

# Silence the "Terminated" job notice that bash 3.2, dash, and ksh93 print when
# wait reaps a job the watchdog killed. (Not "status": zsh reserves that name.)
wait "$cmd" 2>/dev/null
cmd_rc=$?
# The same notice can name the watchdog itself: when the command ends at once, the
# TERM may arrive before the watchdog has installed its trap, so it dies of the signal
# (status 128+15, not 124, which is still the right answer here).
kill -TERM "$watchdog" 2>/dev/null
wait "$watchdog" 2>/dev/null
if [ "$?" -eq 124 ]; then
  exit 124
fi
exit "$cmd_rc"
