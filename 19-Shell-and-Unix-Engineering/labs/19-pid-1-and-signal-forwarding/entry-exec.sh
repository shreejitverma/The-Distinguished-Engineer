#!/bin/sh
# Exec form of an entrypoint script: the shell replaces itself, so the application keeps the PID.
# Usage: entry-exec.sh TARGET LOG
printf 'WRAPPER pid=%s\n' "$$" >>"$2"
exec "$1" serve "$2"
