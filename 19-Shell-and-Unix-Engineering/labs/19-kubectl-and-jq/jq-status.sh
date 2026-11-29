#!/bin/sh
# jq-status.sh INPUT JQ_ARG...: feed INPUT to jq exactly as given (no newline added),
# discard jq's stderr, print its stdout, then print "status=N" with jq's exit status.
input=$1
shift
printf '%s' "$input" | jq "$@" 2>/dev/null
printf 'status=%d\n' "$?"
