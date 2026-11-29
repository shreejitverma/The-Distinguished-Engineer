#!/bin/sh
# probe.sh: print which completion-related commands the shell running this script has.
# Output: one `NAME=yes|no` line per command, from `command -v` (no completion is attempted).
for name in compgen complete compctl zstyle compdef compinit; do
  if command -v "$name" >/dev/null 2>&1; then
    printf '%s=yes\n' "$name"
  else
    printf '%s=no\n' "$name"
  fi
done
