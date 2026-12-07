#!/bin/sh
# landscape-probe.sh: probe shell runtime features and identity across the landscape.
# Usage: landscape-probe.sh <mode> [argument...]

set -e

mode=${1:-identify}

case "$mode" in
  identify)
    # Detect the shell family running this script.
    if [ -n "${BASH_VERSION-}" ]; then
      family="bash"
    elif [ -n "${ZSH_VERSION-}" ]; then
      emulation=$(emulate 2>/dev/null) || emulation=
      if [ "$emulation" = "sh" ]; then
        family="zsh-sh"
      else
        family="zsh"
      fi
    elif [ -n "${YASH_VERSION-}" ]; then
      family="yash"
    elif [ -n "${BB_ASH_VERSION-}" ]; then
      family="busybox"
    elif [ -n "${POSH_VERSION-}" ]; then
      family="posh"
    elif [ -n "${KSH_VERSION-}" ]; then
      case "$KSH_VERSION" in
        *MIRBSD*) family="mksh" ;;
        *93*) family="ksh93" ;;
        *) family="ksh" ;;
      esac
    else
      # Differentiate dash from busybox on systems where variables are not set
      real=$(readlink -f "/proc/$$/exe" 2>/dev/null || true)
      case "$real" in
        *busybox*) family="busybox" ;;
        *) family="dash" ;;
      esac
    fi
    printf 'family: %s\n' "$family"
    ;;
  check-array)
    # Array syntax is parsed inside eval in a command substitution, so a parse error ends
    # only that subshell. The index base is computed from where "beta" sits (indices 1 and
    # 2 only, because index 0 is not valid in every shell that has arrays).
    # shellcheck disable=SC2016 # the expansions belong to the eval string
    if base=$(eval 'arr=(alpha beta)
      if [ "${arr[1]}" = beta ]; then
        echo 0
      elif [ "${arr[2]}" = beta ]; then
        echo 1
      else
        exit 3
      fi' 2>/dev/null); then
      printf 'array: supported base=%s\n' "$base"
    else
      printf 'array: unsupported\n'
      exit 1
    fi
    ;;
  check-dbracket)
    # Both a true and a false test, so a shell that merely accepts the syntax cannot pass; && inside
    # the brackets and an unquoted empty operand need the keyword, so an external [[ command (BusyBox
    # installs one on Alpine, where dash would otherwise find it on PATH) cannot pass either.
    if (eval 'empty=; [[ "alpha" = "alpha" && -z $empty ]] && ! [[ "alpha" = "beta" ]]') 2>/dev/null; then
      printf 'dbracket: supported\n'
    else
      printf 'dbracket: unsupported\n'
      exit 1
    fi
    ;;
  check-wordsplit)
    # Test unquoted parameter expansion field splitting
    words="first second"
    # shellcheck disable=SC2086,SC2248 # intentional unquoted expansion to verify field splitting
    set -- $words
    printf 'wordsplit: %d\n' "$#"
    ;;
  check-pipefail)
    # Supported means the option is accepted and a failing first stage changes the status.
    # The subshell contains the exit that a rejected "set -o" causes in POSIX shells.
    # set +e first: mksh R59 applies errexit inside eval even in an if condition, so the failing
    # pipeline would end the subshell before its status is tested (measured in both matrix images).
    if (
      set +e
      eval 'set -o pipefail; false | true; [ "$?" -ne 0 ]'
    ) 2>/dev/null; then
      printf 'pipefail: supported\n'
    else
      printf 'pipefail: unsupported\n'
      exit 1
    fi
    ;;
  check-enoexec)
    # Test direct execution of a file lacking a shebang
    target=${2:-}
    if [ -z "$target" ] || [ ! -x "$target" ]; then
      printf 'target not executable: %s\n' "$target" >&2
      exit 1
    fi
    shift 2
    "$target" "$@"
    ;;
  *)
    printf 'unknown mode: %s\n' "$mode" >&2
    exit 1
    ;;
esac
