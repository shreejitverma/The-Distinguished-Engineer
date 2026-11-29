#!/bin/sh
# optind.sh: print OPTIND after every getopts call, after the loop, and the operands left.
# POSIX.1-2024 getopts: OPTIND is an integer after an option with an argument and at the end of options,
# and "unspecified, but shall encode the information needed" after a bare option.
set -- -a -b x file
while getopts ab: o; do
  printf 'opt=%s OPTIND=%s\n' "$o" "$OPTIND"
done
printf 'final OPTIND=%s\n' "$OPTIND"
shift $((OPTIND - 1))
printf 'rest=%s\n' "$*"
