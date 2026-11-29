#!/bin/sh
# Simplified excerpt of the Autoconf M4sh prologue (m4sh.m4: AS_BOURNE_COMPATIBLE and
# _AS_SHELL_SANITIZE) plus four of its helper idioms.
# Source it from a script with: . "$lab_dir/prologue.sh"
# It must run under any shell state, so it uses no "set -e" and no "set -u".
# shellcheck disable=SC2034,SC3040 # the variables are read by the sourcing script; "set -o posix" is guarded by a probe

# Be more Bourne compatible (MKS sh: case and globbing are case-insensitive without it).
DUALCASE=1
export DUALCASE

if test ${ZSH_VERSION+y} && (emulate sh) >/dev/null 2>&1; then
  emulate sh
  NULLCMD=:
else
  case $( (set -o) 2>/dev/null) in
    *posix*) set -o posix ;;
    *) ;;
  esac
fi

# IFS must be space, tab, newline, in that order; the first character joins "$*".
as_nl='
'
as_tab=$(printf '\t')
IFS=" $as_tab$as_nl"

PS1='$ '
PS2='> '
PS4='+ '

# Predictable output from locale-dependent utilities.
LC_ALL=C
export LC_ALL
LANGUAGE=C
export LANGUAGE

# Variables that change how the shell or common tools behave: unset each one that is set.
for as_var in BASH_ENV ENV MAIL MAILPATH CDPATH; do
  if eval "test \${$as_var+y}"; then
    if ( (unset "$as_var") || exit 1) >/dev/null 2>&1; then
      unset "$as_var"
    fi
  fi
done
# Assign first so that unset of an unset name cannot fail under odd shells.
CLICOLOR_FORCE='' GREP_OPTIONS=''
unset CLICOLOR_FORCE GREP_OPTIONS

# lab_fn_set_status STATUS: set $? to STATUS without forking.
lab_fn_set_status() {
  return "$1"
}

# lab_fn_exit STATUS: exit with STATUS, even from a "trap 0" or under "set -e".
lab_fn_exit() {
  set +e
  lab_fn_set_status "$1"
  exit "$1"
}

# lab_fn_append VAR VALUE: append VALUE to VAR with no field splitting and no globbing.
# Uses += where the shell has it, because that avoids quadratic growth.
if (eval 'lab_v=1; lab_v+=2; test x"$lab_v" = x12') >/dev/null 2>&1; then
  lab_append_mech=plus-equals
  # shellcheck disable=SC2016 # the body is evaluated later, on purpose
  eval 'lab_fn_append() { eval "$1+=\$2"; }'
else
  lab_append_mech=eval-assign
  lab_fn_append() {
    eval "$1=\$$1\$2"
  }
fi

# lab_fn_arith ARG...: evaluate decimal arithmetic into $lab_val.
# The operands must be separate arguments, and operators must be quoted by the caller.
# LAB_NO_ARITH=1 forces the expr fallback so a test can exercise both paths.
if test "${LAB_NO_ARITH-}" != 1 && (eval 'test $(( 1 + 1 )) = 2') >/dev/null 2>&1; then
  lab_arith_mech=dollar-paren-paren
  # shellcheck disable=SC2016 # the body is evaluated later, on purpose
  eval 'lab_fn_arith() { lab_val=$(( $* )); }'
else
  lab_arith_mech=expr-command
  lab_fn_arith() {
    # shellcheck disable=SC2003 # this branch exists for shells without arithmetic expansion
    # expr exits 1 when the result is 0 or null, which is not a failure here.
    lab_val=$(expr "$@" || test $? -eq 1)
  }
fi

# lab_echo WORD: print WORD and a newline, byte for byte, even if it starts with - or has a backslash.
lab_echo() {
  printf '%s\n' "$1"
}

# lab_path_walk PATH-LIST: print each directory with a trailing slash; an empty field is ./
lab_path_walk() {
  as_save_IFS=$IFS
  IFS=:
  for as_dir in $1; do
    IFS=$as_save_IFS
    case $as_dir in
      '') as_dir=./ ;;
      */) ;;
      *) as_dir=$as_dir/ ;;
    esac
    lab_echo "$as_dir"
  done
  IFS=$as_save_IFS
}

# lab_count ARG...: print the number of arguments.
lab_count() {
  printf '%s\n' "$#"
}
