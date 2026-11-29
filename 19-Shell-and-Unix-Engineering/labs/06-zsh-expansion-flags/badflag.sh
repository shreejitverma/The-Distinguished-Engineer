#!/bin/sh
# badflag.sh: does an invalid parameter expansion flag abort an eval execution,
# and what exit status is captured?
# Usage: badflag.sh
# The bad flag sits in an eval string so non-zsh shells do not abort parsing before start.
# shellcheck disable=SC2034 # x is referenced inside the eval string below
x="sample"
eval ': "${(badflag)x}"' >/dev/null 2>&1
exit_code=$?
printf 'after status=%d\n' "$exit_code"
