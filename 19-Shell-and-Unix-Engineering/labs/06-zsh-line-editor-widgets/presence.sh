#!/bin/sh
# presence.sh: report which line-editor commands the shell running this script has.
# Each line is NAME=yes or NAME=no, decided by `command -v` in this shell, never by its name.
for name in zle bindkey vared bind; do
  if command -v "$name" >/dev/null 2>&1; then
    echo "$name=yes"
  else
    echo "$name=no"
  fi
done
