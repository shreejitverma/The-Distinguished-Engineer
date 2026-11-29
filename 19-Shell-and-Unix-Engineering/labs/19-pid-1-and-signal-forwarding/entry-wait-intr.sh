#!/bin/sh
# wait returns early when a trapped signal arrives, while the child is still running.
# Usage: entry-wait-intr.sh TARGET LOG MARK SECS
log=$2
mark=$3
trap 'echo TRAP-RAN >>"$log"' TERM
"$1" nap "$log" "$mark" "$4" &
child=$!
wait "$child"
status=$?
if kill -0 "$child" 2>/dev/null; then alive=yes; else alive=no; fi
if [ -e "$mark" ]; then marked=yes; else marked=no; fi
echo "FIRST-WAIT status=$status child-alive=$alive mark=$marked" >>"$log"
wait "$child"
echo "SECOND-WAIT status=$?" >>"$log"
