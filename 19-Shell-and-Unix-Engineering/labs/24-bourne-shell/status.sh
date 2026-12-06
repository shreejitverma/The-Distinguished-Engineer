#!/bin/sh
# status.sh MODE [FILE]: print the exit status `$?` the shell assigns in one situation.
# Modes: exit3 (child exits 3), notfound (no such command), notexec (FILE exists, no execute bit),
#        killed (child kills itself with SIGKILL, which no handler can intercept),
#        pipe (the status of `false | true`).
# POSIX.1-2024 XCU 2.8.2: 127 not found, 126 found but not executable, greater than 128 for a
# signal death, in an implementation-defined way; XCU 2.9.2: a pipeline without pipefail has the
# status of its last command.
# The stderr of every probe goes to /dev/null so shell diagnostics ("Killed", "not found") do not mix in.
# shellcheck disable=SC2016,SC2312 # killed passes literal $$ to child sh; pipe tests masked upstream failure
case $1 in
  exit3) sh -c 'exit 3' 2>/dev/null ;;
  notfound) /nonexistent-dir/no-such-command 2>/dev/null ;;
  notexec) "$2" 2>/dev/null ;;
  killed) { sh -c 'kill -KILL $$'; } 2>/dev/null ;;
  pipe) false | true ;;
  *)
    echo "usage: status.sh exit3|notfound|notexec FILE|killed|pipe" >&2
    exit 2
    ;;
esac
echo "$?"
