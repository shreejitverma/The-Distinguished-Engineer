#!/bin/sh
# pidecho: print this process's own pid.
# Run as the last command of a shell, it shows whether the shell exec'd it in place (same pid as
# the shell's $$) or forked it (a new pid).
printf '%s\n' "$$"
