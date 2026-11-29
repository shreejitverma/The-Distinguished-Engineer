#!/bin/sh
# Simplified excerpt of _AS_DETECT_BETTER_SHELL and _AS_REEXEC_WITH_SHELL (m4sh.m4).
# Usage: reexec.sh [--ident]     (invoke it with a path that contains a slash)
# Stage 1 runs under the shell that started it; when CONFIG_SHELL is set it re-executes itself once.

# lab_ident: name the shell that is running this script, from the variable each one sets.
lab_ident() {
  if test ${BASH_VERSION+y}; then
    printf 'bash\n'
  elif test ${ZSH_VERSION+y}; then
    printf 'zsh\n'
  elif test ${YASH_VERSION+y}; then
    printf 'yash\n'
  elif test ${BB_ASH_VERSION+y}; then
    printf 'busybox\n'
  elif test ${POSH_VERSION+y}; then
    printf 'posh\n'
  elif test ${KSH_VERSION+y}; then
    printf 'ksh\n'
  else
    printf 'other\n'
  fi
}

if test "${1-}" = --ident; then
  lab_ident
  exit 0
fi

# Bound the experiment: a missing loop guard would otherwise exec forever.
lab_depth=$((${LAB_DEPTH-0} + 1))
LAB_DEPTH=$lab_depth
export LAB_DEPTH
if test "$lab_depth" -gt 3; then
  printf 'runaway\n'
  exit 99
fi

ident=$(lab_ident)
printf 'stage=%s pid=%s ident=%s guard=%s\n' "$lab_depth" "$$" "$ident" "${_lab_can_reexec-unset}"

if test "${_lab_can_reexec-}" != no && test -n "${CONFIG_SHELL-}"; then
  # The guard is an environment variable so that it survives the exec.
  _lab_can_reexec=no
  export _lab_can_reexec
  # A non-interactive bash would read $BASH_ENV again in the new image.
  BASH_ENV=/dev/null
  ENV=/dev/null
  # CONFIG_SHELL is deliberately unquoted: it may be a command plus arguments, as in m4sh.m4.
  # shellcheck disable=SC2086,SC2248 # word splitting of CONFIG_SHELL is the behavior
  exec $CONFIG_SHELL "$0" ${1+"$@"}
  # Admittedly paranoid: all the known shells bail out after a failed exec.
  printf '%s: could not re-execute with %s\n' "$0" "$CONFIG_SHELL" >&2
  exit 255
fi
# We do not want the guard to propagate to other subprocesses.
unset _lab_can_reexec
