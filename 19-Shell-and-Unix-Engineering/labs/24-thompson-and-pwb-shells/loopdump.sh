#!/bin/sh
# loopdump: Mashey's argument loop (Using a Command Language as a High-Level Programming Language, 1976, 4.2),
# written for a POSIX shell.
# It must be read on standard input, `sh -s a b c < loopdump.sh` with SEEKCTL set, because `goto` and `exit`
# work only by moving the shared offset of the script file on fd 0 (the Sixth Edition design).
: loop
if [ "$#" -eq 0 ]; then "$SEEKCTL" exit; fi
printf '%s\n' "$*"
shift
"$SEEKCTL" goto loop
echo "goto did not move the offset"
exit 3
