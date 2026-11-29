#!/bin/sh
# Report which process runs each shell construct, as the kernel sees it.
# Usage: pids.sh
# Prints one "NAME PID" line per construct.
# "real" PIDs are the $PPID of a child /bin/sh started inside the construct, so they come from the
# kernel's parent links and not from the shell's $$ (which never changes in a subshell).
# Each construct ends with `:` so the shell cannot replace itself with the last command (exec optimization).

# real: print the PID of the process that runs this function's caller.
real() {
  /bin/sh -c 'echo $PPID'
}

printf 'parent %s\n' "$$"
printf 'dollar-in-subshell %s\n' "$( (echo "$$") )"

printf 'subshell '
(
  real
  :
)

comsub_pid=$(
  real
  :
)
printf 'comsub %s\n' "$comsub_pid"

# The first stage always runs in a forked process.
{
  printf 'pipe-first '
  real
  :
} | cat

# The last stage runs in the current shell in some shells and in a fork in others.
: | {
  printf 'pipe-last '
  real
  :
}

{
  printf 'async '
  real
  :
} &
wait
