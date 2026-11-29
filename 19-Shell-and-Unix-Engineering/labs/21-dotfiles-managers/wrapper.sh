#!/bin/sh
# wrapper.sh: the day-to-day `config` wrapper of the bare-repository recipe, written two ways.
# Usage: wrapper.sh PROBE bad|good ARG...
#   PROBE  a program that prints its arguments (the lab's showargs.sh), standing in for git.
#   bad    forwards the arguments with an unquoted $@, as the published Atlassian function does.
#   good   forwards them with "$@".
# Prints the argument list the probe received for `--git-dir=... --work-tree=... ARG...`.
set -u
[ "$#" -ge 2 ] || {
  printf 'usage: wrapper.sh PROBE bad|good ARG...\n' >&2
  exit 2
}
probe=$1
kind=$2
shift 2

cfg_good() {
  "$probe" --git-dir=/home/u/.cfg --work-tree=/home/u "$@"
}

cfg_bad() {
  # shellcheck disable=SC2068 # the unquoted expansion is the defect this probe demonstrates
  "$probe" --git-dir=/home/u/.cfg --work-tree=/home/u $@
}

case $kind in
  bad) cfg_bad "$@" ;;
  good) cfg_good "$@" ;;
  *)
    printf 'unknown kind: %s\n' "$kind" >&2
    exit 2
    ;;
esac
