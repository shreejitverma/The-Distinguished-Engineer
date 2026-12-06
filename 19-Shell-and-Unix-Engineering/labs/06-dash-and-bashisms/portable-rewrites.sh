#!/bin/sh
# portable-rewrites: POSIX replacements for the bashisms that dash rejects or silently mishandles.
# Usage: portable-rewrites.sh SUBCOMMAND ARG...
#   replace-all STRING FROM TO   replace every literal FROM (non-empty) with TO, like ${s//FROM/TO}
#   substr STRING OFFSET LENGTH  characters from a 0-based OFFSET, like ${s:OFFSET:LENGTH}
#   upper STRING | lower STRING  ASCII case change, like ${s^^} and ${s,,}
#   indirect NAME                value of the variable called NAME, like ${!NAME}
#   nth INDEX ARG...             ARG number INDEX counting from 0, like ${array[INDEX]}
#   contains STRING SUBSTRING    exit 0 when STRING contains SUBSTRING, like [[ $s == *$sub* ]]
#   first-status CMD1 CMD2       print the exit status of CMD1 in the pipeline CMD1 | CMD2,
#                                like ${PIPESTATUS[0]}; each command is a single word
# Exit status: 0 on success, 1 for a failed lookup, 2 for a bad argument, 64 for a bad subcommand.

# is_uint WORD: succeed when WORD is a decimal number without a leading zero, so that no shell
# can read it as octal inside $(( )) or shift (dash and bash treat 08 as an error).
is_uint() {
  case $1 in
    '' | *[!0-9]* | 0?*) return 1 ;;
    *) return 0 ;;
  esac
}

replace_all() {
  rest=$1
  from=$2
  to=$3
  out=
  if [ -z "$from" ]; then
    echo "replace-all: FROM must not be empty" >&2
    return 2
  fi
  while :; do
    case $rest in
      *"$from"*)
        out=$out${rest%%"$from"*}$to
        rest=${rest#*"$from"}
        ;;
      *) break ;;
    esac
  done
  printf '%s\n' "$out$rest"
}

substr() {
  rest=$1
  off=$2
  len=$3
  out=
  if ! is_uint "$off" || ! is_uint "$len"; then
    echo "substr: OFFSET and LENGTH must be decimal numbers without a leading zero" >&2
    return 2
  fi
  while [ "$off" -gt 0 ] && [ -n "$rest" ]; do
    rest=${rest#?}
    off=$((off - 1))
  done
  while [ "$len" -gt 0 ] && [ -n "$rest" ]; do
    tail=${rest#?}
    out=$out${rest%"$tail"}
    rest=$tail
    len=$((len - 1))
  done
  printf '%s\n' "$out"
}

indirect() {
  case $1 in
    '' | [0-9]* | *[!A-Za-z0-9_]*)
      echo "indirect: NAME must be a shell identifier" >&2
      return 2
      ;;
    *) ;;
  esac
  eval "printf '%s\\n' \"\${$1}\""
}

nth() {
  idx=$1
  shift
  if ! is_uint "$idx" && [ "$idx" != 0 ]; then
    echo "nth: INDEX must be a decimal number without a leading zero" >&2
    return 2
  fi
  if [ "$idx" -ge "$#" ]; then
    echo "nth: index out of range" >&2
    return 1
  fi
  shift "$idx"
  printf '%s\n' "$1"
}

contains() {
  case $1 in
    *"$2"*) return 0 ;;
    *) return 1 ;;
  esac
}

# first_status CMD1 CMD2: fd 3 keeps the real stdout, fd 4 is the capture channel of the command
# substitution, so the status of the left side travels around the pipe without PIPESTATUS.
# POSIX requires a shell to wait only for the last command of a pipeline, and ksh93 does just that,
# so the wait keeps the substitution open until the left side has written its status.
first_status() {
  exec 3>&1
  st=$(
    {
      {
        # shellcheck disable=SC2312 # the next line sends this status around the pipe, the technique under test
        "$1"
        echo "$?" >&4
      } | "$2" >&3
      wait
    } 4>&1
  )
  exec 3>&-
  printf '%s\n' "$st"
}

usage() {
  echo "usage: portable-rewrites.sh replace-all|substr|upper|lower|indirect|nth|contains|first-status ARG..." >&2
  exit 64
}

# need WANT HAVE: leave with the usage message unless the argument count matches.
need() {
  [ "$2" -eq "$1" ] || usage
}

sub=${1:-}
[ "$#" -gt 0 ] && shift
case $sub in
  replace-all)
    need 3 "$#"
    replace_all "$@"
    ;;
  substr)
    need 3 "$#"
    substr "$@"
    ;;
  upper)
    need 1 "$#"
    printf '%s\n' "$1" | tr '[:lower:]' '[:upper:]'
    ;;
  lower)
    need 1 "$#"
    printf '%s\n' "$1" | tr '[:upper:]' '[:lower:]'
    ;;
  indirect)
    need 1 "$#"
    indirect "$1"
    ;;
  nth)
    [ "$#" -ge 2 ] || usage
    nth "$@"
    ;;
  contains)
    need 2 "$#"
    contains "$1" "$2"
    ;;
  first-status)
    need 2 "$#"
    first_status "$1" "$2"
    ;;
  *) usage ;;
esac
