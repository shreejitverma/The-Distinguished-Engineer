#!/bin/sh
# Shell form: the shell stays alive as the parent, has no trap, and does not exec.
# Usage: entry-naive.sh TARGET LOG
"$1" serve "$2"
status=$?
printf 'WRAPPER-RESUMED status=%s\n' "$status" >>"$2"
exit "$status"
