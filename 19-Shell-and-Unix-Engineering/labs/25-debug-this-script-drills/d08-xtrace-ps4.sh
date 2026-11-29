#!/bin/sh
# Drill 8: an execution trace that names the script line of every command.
# Usage: d08-xtrace-ps4.sh
# The trace goes to standard error, the program's own output to standard output.
# shellcheck disable=SC2016 # PS4 is expanded by the shell at trace time, not now
PS4='+ ${LINENO}: '
set -x
x=1
y=$((x + 1))
echo "$y"
