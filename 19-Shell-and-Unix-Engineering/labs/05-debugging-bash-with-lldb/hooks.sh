#!/bin/sh
# Probe the script-level debugging hooks that mirror what lldb shows in bash's C state.
# Usage: hooks.sh MODE [SCRATCH_FILE]
#   command   print $BASH_COMMAND from inside a DEBUG trap (bash), or whether it is unset (other shells)
#   extdebug  show that a DEBUG trap returning non-zero skips the next command under `shopt -s extdebug`
#   noskip    the same trap without extdebug: the command still runs
#   xtracefd  send xtrace to SCRATCH_FILE through BASH_XTRACEFD and show where the trace landed
#   bashpid   print $BASHPID, $$, and the real PID of a subshell
#   lineno    print $LINENO twice, on two known lines
#   gate      start a subshell that records its $BASHPID, stops itself with SIGSTOP, then records that it resumed
#             (SCRATCH_FILE is a path prefix; the files PREFIX.pid and PREFIX.resumed are created)
# shellcheck disable=SC3028,SC3044,SC3047 # the probe deliberately exercises bash-only features, each behind its own mode
mode=${1:?usage: hooks.sh MODE [SCRATCH_FILE]}

case $mode in
  command)
    if [ -z "${BASH_VERSION-}" ]; then
      echo "BASH_COMMAND=${BASH_COMMAND-unset}"
      exit 0
    fi
    trap 'printf "cmd=<%s>\n" "$BASH_COMMAND"' DEBUG
    # The word is single-quoted so that layout tools cannot normalize the blanks the probe depends on.
    eval 'echo   a    b  # a comment'
    ;;
  extdebug | noskip)
    [ "$mode" = extdebug ] && shopt -s extdebug
    # The trap fails for exactly one command, selected by its printed text.
    trap '[ "$BASH_COMMAND" != "echo skipped" ]' DEBUG
    echo skipped
    echo ran
    ;;
  xtracefd)
    exec 3>"${2:?scratch file}"
    BASH_XTRACEFD=3
    PS4='T '
    set -x
    echo traced
    set +x
    exec 3>&-
    ;;
  bashpid)
    (
      printf 'bashpid %s\n' "${BASHPID-unset}"
      printf 'dollar %s\n' "$$"
      printf 'real '
      /bin/sh -c 'echo $PPID'
      :
    )
    ;;
  gate)
    prefix=${2:?scratch prefix}
    (
      printf '%s\n' "$BASHPID" >"$prefix.pid"
      kill -STOP "$BASHPID"
      : >"$prefix.resumed"
    ) &
    wait
    ;;
  lineno)
    echo "first $LINENO"
    echo "second $LINENO"
    ;;
  *)
    echo "unknown mode: $mode" >&2
    exit 2
    ;;
esac
