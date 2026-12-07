#!/bin/sh
# LeetCode 193 Valid Phone Numbers: print the lines that are "(xxx) xxx-xxxx" or "xxx-xxx-xxxx".
# POSIX ERE, no \d and no -P, so GNU, BSD, macOS and BusyBox grep agree.
# grep exits 1 for "no match", which is an answer here and not a failure; 2 or more is a failure.
# FILE is a grep operand, not a redirection: a failed redirection can exit with status 1,
# which the shell would then be unable to tell apart from "no match".
# usage: valid-phone-numbers.sh FILE
if [ "$#" -ne 1 ]; then
  echo "usage: valid-phone-numbers.sh FILE" >&2
  exit 2
fi
grep -E '^([0-9]{3}-|\([0-9]{3}\) )[0-9]{3}-[0-9]{4}$' -- "$1"
# status is read-only in native zsh (an alias of ?), so the exit code lives in rc.
rc=$?
if [ "$rc" -le 1 ]; then
  exit 0
fi
exit "$rc"
