#!/bin/sh
# Print this process's pid and its parent's pid, so a caller can count the forks between itself and
# this probe: "probe PID PPID".
printf 'probe %s %s\n' "$$" "$PPID"
