#!/bin/sh
# LeetCode 195 Tenth Line: print line N (default 10), nothing if the file is shorter.
# sed quits right after printing, so it stops reading as soon as it has the line.
# The ";q;}" spelling is the one POSIX allows: a closing brace must follow a newline or a semicolon.
# N is checked before it is put into the sed script, so it cannot smuggle in another command.
# usage: tenth-line.sh FILE [N]
if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  echo "usage: tenth-line.sh FILE [N]" >&2
  exit 2
fi
n=${2-10}
case $n in
  '' | *[!0-9]*)
    echo "tenth-line.sh: N must be a positive integer" >&2
    exit 2
    ;;
  *) ;;
esac
if [ "$n" -lt 1 ]; then
  echo "tenth-line.sh: N must be a positive integer" >&2
  exit 2
fi
sed -n "${n}{p;q;}" <"$1"
