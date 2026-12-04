#!/bin/sh
# agentctl: a small file-store command designed to be driven by a coding agent.
# It stores named entries as files under a root directory.
#
# Usage: agentctl.sh [-n] [-y] [-r ROOT] COMMAND [-n] [-y] [-r ROOT] [--] [OPERAND...]
#   put NAME          read stdin, store it as ROOT/NAME atomically (temp file in ROOT, then rename)
#   rm NAME...        remove entries; asks on a terminal, needs -y anywhere else
#   await NAME SECS   wait up to SECS seconds (0-3600) for ROOT/NAME to exist
#   help              print this text
# Options (accepted before or after COMMAND): -n dry run, -y assume yes, -r ROOT (or AGENTCTL_ROOT).
# Exit status: 0 done or already done, 2 usage error, 3 refused (no side effect), 4 timeout, 1 I/O error.
# Design rules this script demonstrates: every operand is validated before any side effect, nothing
# prompts unless stdin and stderr are both terminals, the root is explicit, mutations are idempotent,
# a dry run writes nothing, and a failed put leaves the old entry untouched.

LC_ALL=C
export LC_ALL
unset IFS

PROG=agentctl
DRY=0
YES=0
ROOT=${AGENTCTL_ROOT-}
TMP=

usage() {
  cat <<'USAGE'
usage: agentctl.sh [-n] [-y] [-r ROOT] COMMAND [--] [OPERAND...]
  put NAME          read stdin, store it as ROOT/NAME atomically
  rm NAME...        remove entries (asks on a terminal, needs -y elsewhere)
  await NAME SECS   wait up to SECS seconds for ROOT/NAME
  help              print this text
options: -n dry run, -y assume yes, -r ROOT (or AGENTCTL_ROOT); use -- before a NAME that starts with -
exit status: 0 done or already done, 2 usage error, 3 refused, 4 timeout, 1 I/O error
USAGE
}

die_usage() {
  printf '%s: usage error: %s\n' "$PROG" "$1" >&2
  printf '%s: run "%s help" for the syntax\n' "$PROG" "$PROG" >&2
  exit 2
}

refuse() {
  printf '%s: refused: %s\n' "$PROG" "$1" >&2
  exit 3
}

cleanup() {
  if [ -n "$TMP" ]; then
    rm -f -- "$TMP"
  fi
}

# valid_name NAME: one path component of [A-Za-z0-9._-], not empty, not starting with a dot.
valid_name() {
  case $1 in
    '' | .*) return 1 ;;
    *[!A-Za-z0-9._-]*) return 1 ;;
    *) return 0 ;;
  esac
}

# confirm PROMPT: succeed on -y, or on "y" from a terminal; never read stdin otherwise.
confirm() {
  if [ "$YES" = 1 ]; then
    return 0
  fi
  if [ -t 0 ] && [ -t 2 ]; then
    printf '%s? [y/N] ' "$1" >&2
    answer=
    IFS= read -r answer || answer=
    case $answer in
      y | Y | yes) return 0 ;;
      *) refuse "not confirmed" ;;
    esac
  fi
  refuse "cannot confirm: $1, no terminal, pass -y"
}

cmd_put() {
  [ "$#" -eq 1 ] || die_usage "put takes exactly one NAME"
  valid_name "$1" || die_usage "invalid NAME"
  name=$1
  dest=$ROOT/$name
  if [ -d "$dest" ]; then
    refuse "$name is a directory"
  fi
  if [ "$DRY" = 1 ]; then
    printf 'would write %s\n' "$name"
    return 0
  fi
  if [ -t 0 ]; then
    refuse "put reads stdin and stdin is a terminal"
  fi
  TMP=$(mktemp "$ROOT/.put.XXXXXX") || exit 1
  trap cleanup EXIT
  cat >"$TMP" || exit 1
  [ -s "$TMP" ] || refuse "empty input, $name left untouched"
  if [ -f "$dest" ] && cmp -s "$TMP" "$dest"; then
    printf 'unchanged %s\n' "$name"
    return 0
  fi
  mv -f -- "$TMP" "$dest" || exit 1
  TMP=
  printf 'written %s\n' "$name"
}

cmd_rm() {
  [ "$#" -ge 1 ] || die_usage "rm takes one or more NAMEs"
  for name; do
    valid_name "$name" || die_usage "invalid NAME"
  done
  for name; do
    if [ -d "$ROOT/$name" ] && [ ! -L "$ROOT/$name" ]; then
      refuse "$name is a directory"
    fi
  done
  if [ "$DRY" = 1 ]; then
    for name; do
      if [ -e "$ROOT/$name" ] || [ -L "$ROOT/$name" ]; then
        printf 'would remove %s\n' "$name"
      else
        printf 'absent %s\n' "$name"
      fi
    done
    return 0
  fi
  confirm "remove $# entries from $ROOT"
  for name; do
    if [ -e "$ROOT/$name" ] || [ -L "$ROOT/$name" ]; then
      rm -f -- "$ROOT/$name" || exit 1
      printf 'removed %s\n' "$name"
    else
      printf 'absent %s\n' "$name"
    fi
  done
}

cmd_await() {
  [ "$#" -eq 2 ] || die_usage "await takes NAME and SECS"
  valid_name "$1" || die_usage "invalid NAME"
  case $2 in
    '' | *[!0-9]* | 0?* | ????*) die_usage "SECS must be 0-3600" ;;
    *) ;;
  esac
  [ "$2" -le 3600 ] || die_usage "SECS must be 0-3600"
  left=$2
  while :; do
    if [ -e "$ROOT/$1" ]; then
      printf 'present %s\n' "$1"
      return 0
    fi
    if [ "$left" -le 0 ]; then
      printf 'timeout %s\n' "$1"
      exit 4
    fi
    sleep 1
    left=$((left - 1))
  done
}

for arg in "$@"; do
  case $arg in
    --) break ;;
    --help | -h)
      usage
      exit 0
      ;;
    *) ;;
  esac
done

# Two getopts passes over the same list: options before COMMAND, then OPTIND=1 and options after it.
# The loop runs where it shifts, never in a helper function: posh's getopts is libc getopt(3), which
# glibc lets permute the list it scans, so a helper would scan a reordered copy and shift the original.
cmd=
while :; do
  OPTIND=1
  while getopts ':nyr:' opt; do
    case $opt in
      n) DRY=1 ;;
      y) YES=1 ;;
      r) ROOT=$OPTARG ;;
      :) die_usage "option -$OPTARG needs a value" ;;
      '?') die_usage "unknown option -$OPTARG" ;;
      *) die_usage "internal error on option $opt" ;;
    esac
  done
  shift "$((OPTIND - 1))"
  [ -z "$cmd" ] || break
  [ "$#" -ge 1 ] || die_usage "missing COMMAND"
  cmd=$1
  shift
  case $cmd in
    help)
      usage
      exit 0
      ;;
    put | rm | await) ;;
    *) die_usage "unknown command $cmd" ;;
  esac
done
[ -n "$ROOT" ] || die_usage "no root, pass -r ROOT or set AGENTCTL_ROOT"
[ "$ROOT" != / ] || refuse "root / is not allowed"
[ -d "$ROOT" ] || refuse "root $ROOT is not a directory"

case $cmd in
  put) cmd_put "$@" ;;
  rm) cmd_rm "$@" ;;
  await) cmd_await "$@" ;;
  *) die_usage "internal error on command $cmd" ;;
esac
