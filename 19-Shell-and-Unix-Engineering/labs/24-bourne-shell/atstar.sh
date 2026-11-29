#!/bin/sh
# atstar.sh: print how "$@", "$*", $* and ${1+"$@"} expand for the arguments given.
# Usage: atstar.sh [ARG...]
# Each line is the form, then the "<count> args: <a1> <a2> ..." that show() prints for it.
# The forms are the ones Bourne's 1978 paper defines: "$*" is "$1 $2 ..." and "$@" is "$1" "$2" ...
show() {
  printf '%s args:' "$#"
  if [ "$#" -gt 0 ]; then
    printf ' <%s>' "$@"
  fi
  printf '\n'
}

# shellcheck disable=SC2016 # the dollar signs are labels to print, not expansions
printf '"$@" '
show "$@"
# shellcheck disable=SC2016 # label
printf '"$*" '
show "$*"
# shellcheck disable=SC2016 # label
printf '${1+"$@"} '
# shellcheck disable=SC2086,SC2248 # the unquoted outer expansion is the idiom under test
show ${1+"$@"}
IFS=:
# shellcheck disable=SC2016 # label
printf 'IFS=: "$*" '
show "$*"
