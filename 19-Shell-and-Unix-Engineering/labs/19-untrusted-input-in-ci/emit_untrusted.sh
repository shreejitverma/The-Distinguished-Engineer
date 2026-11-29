#!/bin/sh
# emit_untrusted.sh: print stdin to stdout between ::stop-commands::TOKEN and ::TOKEN::, so that
# untrusted text cannot be read as workflow commands (the documented use of stop-commands).
# LAB_TOKEN overrides the random token, to model a workflow that hard-codes one.
set -eu
if [ -n "${LAB_TOKEN-}" ]; then
  token=$LAB_TOKEN
else
  rand=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
  token=stopcmd_$rand
fi
printf '::stop-commands::%s\n' "$token"
awk '1'
printf '::%s::\n' "$token"
