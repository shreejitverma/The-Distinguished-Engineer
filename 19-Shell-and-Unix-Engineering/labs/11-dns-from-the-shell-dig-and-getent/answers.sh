#!/bin/sh
# answers.sh MODE FILE: count the lines of FILE (the saved output of `dig +short`) two ways.
#   split   unquoted expansion into positional parameters, the idiom `for ip in $(dig +short ...)` relies on
#   read    a `read -r` loop over the file, which splits on lines and never on IFS or the shell's word rules
set -u
mode=$1
file=$2

case $mode in
  split)
    out=$(cat "$file")
    # shellcheck disable=SC2086,SC2248 # the unquoted expansion is the behavior under test
    set -- $out
    echo "$#"
    ;;
  read)
    n=0
    while IFS= read -r line; do
      [ -n "$line" ] && n=$((n + 1))
    done <"$file"
    echo "$n"
    ;;
  *)
    echo "usage: answers.sh split|read FILE" >&2
    exit 2
    ;;
esac
