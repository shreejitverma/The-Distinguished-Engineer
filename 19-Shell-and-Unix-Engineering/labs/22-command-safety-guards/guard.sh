#!/bin/sh
# guard.sh: classify a shell command string as allow, ask or deny without running it.
# Usage: guard.sh COMMAND_STRING
# Prints "VERDICT<TAB>RULE" (see guard.awk). The string is passed through the environment,
# never through awk -v, so backslashes reach the lexer untouched.
if [ "$#" -ne 1 ]; then
  echo "usage: guard.sh COMMAND_STRING" >&2
  exit 64
fi
here=${0%/*}
GUARD_CMD=$1
export GUARD_CMD
exec awk -f "$here/guard.awk"
