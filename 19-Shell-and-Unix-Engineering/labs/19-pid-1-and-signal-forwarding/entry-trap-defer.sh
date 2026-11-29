#!/bin/sh
# A trap set while a foreground command runs is deferred until that command completes.
# Usage: entry-trap-defer.sh TARGET LOG MARK SECS
log=$2
mark=$3
trap 'if [ -e "$mark" ]; then echo TRAP-AFTER-FOREGROUND-COMMAND; else echo TRAP-BEFORE-FOREGROUND-COMMAND; fi >>"$log"' TERM
"$1" nap "$log" "$mark" "$4"
echo FOREGROUND-DONE >>"$log"
