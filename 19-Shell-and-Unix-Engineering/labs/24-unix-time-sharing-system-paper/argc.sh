#!/bin/sh
# argc.sh: print the argument count, then each argument between angle brackets.
printf "%d" "$#"
for a in "$@"; do
  printf " <%s>" "$a"
done
printf '\n'
