#!/bin/sh
# zrun.sh NAME [ARG...]: run the zsh script NAME.zsh next to this file under `zsh -f`.
# The scripts under test are zsh code, so this POSIX wrapper is what the shell under test runs;
# it fails (status 127) when no zsh is installed, so a missing zsh can never pass silently.
dir=$(cd "$(dirname "$0")" && pwd) || exit 1
name=$1
shift
if ! command -v zsh >/dev/null 2>&1; then
  echo "zrun.sh: zsh not found" >&2
  exit 127
fi
LABDIR=$dir
export LABDIR
exec zsh -f "$dir/$name.zsh" "$@"
