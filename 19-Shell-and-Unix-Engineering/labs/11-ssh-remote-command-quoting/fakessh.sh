#!/bin/sh
# fakessh: a model of the string handling in a real `ssh HOST COMMAND...` plus the remote sshd.
# It does not open a network connection; it reproduces the two steps that matter for quoting.
#   1. The client joins the command arguments with single spaces into ONE string
#      (openssh-portable ssh.c, main: sshbuf_putf(command, "%s%s", i ? " " : "", av[i])).
#   2. The server runs the user's login shell as `SHELL -c STRING` (session.c, do_child).
# The remote shell is REMOTE_SH, else LAB_SHELL, else sh; it may hold several words ("zsh --emulate sh").
# Like ssh, it drains its standard input into the remote command unless -n is given.
# Usage: fakessh.sh [-n] HOST [--] ARG...
nflag=0
if [ "${1-}" = -n ]; then
  nflag=1
  shift
fi
if [ "$#" -lt 2 ]; then
  echo "usage: fakessh.sh [-n] HOST [--] ARG..." >&2
  exit 255
fi
shift
if [ "${1-}" = -- ]; then
  shift
fi
if [ "$#" -eq 0 ]; then
  echo "fakessh: no command (an interactive login shell is not modelled)" >&2
  exit 255
fi
cmd=
n=0
for a in "$@"; do
  if [ "$n" -gt 0 ]; then
    cmd="$cmd $a"
  else
    cmd=$a
  fi
  n=$((n + 1))
done
rsh=${REMOTE_SH:-${LAB_SHELL:-sh}}
LAB_SIDE=remote
export LAB_SIDE
# The shell name may carry options, so it is split by a second parse; the command stays in $cmd.
if [ "$nflag" -eq 1 ]; then
  eval "$rsh -c \"\$cmd\"" </dev/null
else
  # shellcheck disable=SC2312 # the model returns the remote command's status, not the forwarding cat's
  cat | (
    eval "$rsh -c \"\$cmd\""
    remote_status=$?
    # Keep the pipe open and drain it even if the remote command exits without reading.
    cat >/dev/null
    exit "$remote_status"
  )
fi
