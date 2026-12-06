#!/bin/sh
# shellenv-lines.sh: run the PATH and MANPATH lines that `brew shellenv` prints for sh-family shells.
#
# Usage:
#   shellenv-lines.sh path PATH_VALUE|UNSET   evaluate the PATH line with the given initial PATH
#   shellenv-lines.sh manpath                 evaluate the MANPATH line against the exported MANPATH
# The lines are copied from the output of `brew shellenv bash` (brew 7.0.17-35, source in
# Library/Homebrew/cmd/shellenv.sh). They sit in eval strings so that source formatting cannot change them.
set -u

# shellcheck disable=SC2034 # HOMEBREW_PREFIX is read by the evaluated lines
HOMEBREW_PREFIX=/opt/h
mode=${1-}

case $mode in
  path)
    [ "$#" -eq 2 ] || {
      echo "usage: shellenv-lines.sh path PATH_VALUE|UNSET" >&2
      exit 2
    }
    caller_path=${PATH-}
    if [ "$2" = UNSET ]; then
      unset PATH
    else
      PATH=$2
    fi
    # shellcheck disable=SC2016 # the line is evaluated by this shell, not expanded here
    eval 'export PATH="${HOMEBREW_PREFIX}/bin:${HOMEBREW_PREFIX}/sbin${PATH+:$PATH}"'
    result=$PATH
    # printf is not built in to posh or mksh, and yash runs its printf only when PATH finds one,
    # so print with the caller's PATH back in place.
    PATH=$caller_path
    printf '<%s>\n' "$result"
    ;;
  manpath)
    # shellcheck disable=SC2016 # the line is evaluated by this shell, not expanded here
    eval '[ -z "${MANPATH-}" ] || { export MANPATH="${MANPATH%"${MANPATH##*[!:]}"}"; export MANPATH=":${MANPATH#"${MANPATH%%[!:]*}"}"; };'
    printf '<%s>\n' "${MANPATH-unset}"
    ;;
  *)
    echo "shellenv-lines.sh: unknown mode: ${mode:-<none>}" >&2
    exit 2
    ;;
esac
