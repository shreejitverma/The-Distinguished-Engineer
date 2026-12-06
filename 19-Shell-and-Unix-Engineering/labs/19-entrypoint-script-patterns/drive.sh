#!/bin/sh
# drive.sh MODE WRAPPER [ARG...]: start WRAPPER as a background process under the shell named by
# LAB_SHELL (a command plus optional arguments, split on spaces) and report what it did.
# Modes:
#   pid     run WRAPPER ARG... to completion; print the pid the shell started and the pid that
#           the app (app.sh) printed for itself
#   signal  run WRAPPER ARG... READY TERM (child.sh's arguments are appended), wait until the
#           child is ready, send SIGTERM to WRAPPER, then print the outcome
# Scratch files go under DRIVE_TMP (default TMPDIR, then /tmp), in a fresh mktemp -d directory.
set -u
mode=$1
wrapper=$2
shift 2
dir=$(mktemp -d "${DRIVE_TMP:-${TMPDIR:-/tmp}}/drive.XXXXXX") || exit 70
shell=${LAB_SHELL:-sh}

case $mode in
  pid)
    # exec makes $! the shell itself: yash would otherwise fork the async subshell and then fork again.
    # shellcheck disable=SC2086,SC2248 # LAB_SHELL is a command plus arguments, split on spaces
    exec $shell "$wrapper" "$@" >"$dir/out" 2>"$dir/err" &
    spawned=$!
    if wait "$spawned"; then rc=0; else rc=$?; fi
    app=$(sed -n 's/^pid: //p' "$dir/out")
    printf 'spawned=%s app=%s status=%s\n' "$spawned" "$app" "$rc"
    ;;
  signal)
    ready=$dir/ready
    termfile=$dir/term
    # shellcheck disable=SC2086,SC2248 # LAB_SHELL is a command plus arguments, split on spaces
    exec $shell "$wrapper" "$@" "$ready" "$termfile" >"$dir/out" 2>"$dir/err" &
    wrapper_pid=$!
    n=0
    while [ ! -s "$ready" ] && [ "$n" -lt 100 ]; do
      /bin/sleep 0.1
      n=$((n + 1))
    done
    if [ ! -s "$ready" ]; then
      kill -KILL "$wrapper_pid" 2>/dev/null
      echo "drive.sh: the child never became ready" >&2
      exit 70
    fi
    child=$(cat "$ready")
    kill -TERM "$wrapper_pid"
    # The wait is in a group so that a shell's "Terminated" job notice does not reach the output.
    { if wait "$wrapper_pid"; then rc=0; else rc=$?; fi; } 2>/dev/null
    if kill -0 "$child" 2>/dev/null; then
      alive=yes
      kill -KILL "$child" 2>/dev/null
    else
      alive=no
    fi
    if [ -s "$termfile" ]; then seen=yes; else seen=no; fi
    printf 'wrapper=%s child=%s status=%s child-alive=%s term-seen=%s\n' \
      "$wrapper_pid" "$child" "$rc" "$alive" "$seen"
    ;;
  *)
    echo "usage: drive.sh pid|signal WRAPPER [ARG...]" >&2
    exit 64
    ;;
esac
