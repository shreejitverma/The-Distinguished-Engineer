#!/bin/sh
# Test double for rm: append each argument to the file named by RM_LOG, one per line, and delete nothing.
# The lab points RM_CMD at this script so a destructive command can be observed safely.
: "${RM_LOG:?RM_LOG must name the log file}"
for arg in "$@"; do
  printf '%s\n' "$arg" >>"$RM_LOG"
done
