#!/bin/sh
# brew-guard.sh: the first lines of bin/brew, which are written in POSIX sh syntax on purpose.
#
# bin/brew starts with `#!/bin/bash -pu`, but a user can still run `sh bin/brew` or `zsh bin/brew`.
# The guard must therefore parse and fail cleanly under any shell, using only a single-bracket test.
# Usage: brew-guard.sh   (prints "bash-ok" under bash; otherwise the error bin/brew prints, exit status 1)
set -u
# Single brackets are needed here for POSIX compatibility.
if [ -z "${BASH_VERSION:-}" ]; then
  echo "Error: Bash is required to run brew." >&2
  exit 1
fi
echo bash-ok
