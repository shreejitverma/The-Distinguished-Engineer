#!/bin/sh
# ppid-helper: write the pid of the process that started this script to the file named by $1.
# The parent is whichever shell process forked this helper, so fork-probe.sh where can tell
# whether a construct ran in the main shell or in a forked child.
printf '%s\n' "$PPID" >"${1:?file}"
