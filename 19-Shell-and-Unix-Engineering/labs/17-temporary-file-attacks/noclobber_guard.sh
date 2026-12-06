#!/usr/bin/env sh
# Demonstrating atomic noclobber protection against pre-existing files/symlinks
set -eu

target_path="$1"
payload="$2"

# Enable noclobber
set -C

# Attempt to write to target path
# Under POSIX XCU 2.7.2, redirection with > must fail if file or symlink to regular file exists
# Redirect stderr on the enclosing group to catch the shell's redirection diagnostic.
if { printf '%s\n' "$payload" >"$target_path"; } 2>/dev/null; then
  printf 'RESULT: SUCCESS\n'
else
  printf 'RESULT: BLOCKED\n'
fi
