#!/bin/sh
# emit_output.sh MODE NAME: append one NAME=VALUE record to the file named by $GITHUB_OUTPUT.
#   unsafe  printf 'NAME=VALUE': the pattern in most copied snippets
#   fixed   heredoc form with the constant delimiter EOF, as in the GitHub documentation example
#   safe    heredoc form with an unpredictable delimiter; fails closed if the value contains it
# Environment: VALUE is the untrusted value, GITHUB_OUTPUT the target file, LAB_DELIM a delimiter
# override for the safe mode (a test uses it to force a collision).
set -eu
if [ "$#" -ne 2 ]; then
  echo "usage: emit_output.sh MODE NAME" >&2
  exit 2
fi
mode=$1
name=$2
case $mode in
  unsafe)
    printf '%s=%s\n' "$name" "$VALUE" >>"$GITHUB_OUTPUT"
    ;;
  fixed)
    printf '%s<<EOF\n%s\nEOF\n' "$name" "$VALUE" >>"$GITHUB_OUTPUT"
    ;;
  safe)
    if [ -n "${LAB_DELIM-}" ]; then
      delim=$LAB_DELIM
    else
      rand=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
      delim=ghadelimiter_$rand
    fi
    if printf '%s\n' "$VALUE" | grep -qxF -e "$delim"; then
      echo "emit_output: the value contains the delimiter" >&2
      exit 1
    fi
    printf '%s<<%s\n%s\n%s\n' "$name" "$delim" "$VALUE" "$delim" >>"$GITHUB_OUTPUT"
    ;;
  *)
    echo "emit_output: unknown mode $mode" >&2
    exit 2
    ;;
esac
