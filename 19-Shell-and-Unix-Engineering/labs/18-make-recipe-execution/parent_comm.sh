#!/bin/sh
# parent_comm.sh: print the command name of this process's parent as "parent=NAME".
# GNU make runs a recipe line without a shell when the line has no shell metacharacter,
# so the parent of this probe is make itself; with a metacharacter the parent is the shell.
# Usage: parent_comm.sh
ppid=$PPID
name=
if [ -r "/proc/$ppid/comm" ]; then
  name=$(cat "/proc/$ppid/comm")
else
  name=$(ps -o comm= -p "$ppid")
fi
printf 'parent=%s\n' "${name##*/}"
