#!/bin/sh
# Feed commands to an interactive shell over a pipe and print everything it writes.
# The shell under test (LAB_SHELL) is started again as `$LAB_SHELL $DRIVE_FLAGS -i`, so its
# prompt code runs exactly as it does at a terminal, except that stdin is not a tty.
# Usage: prompt-drive.sh PS1 [COMMAND...]
# Environment: LAB_SHELL (default sh), DRIVE_FLAGS (extra shell flags), DRIVE_HOME and
# DRIVE_CWD (directories that already exist), DRIVE_PS2 (optional PS2), and any other variable
# the caller exports (PS0, PROMPT_COMMAND, CNT) is inherited by the interactive shell.
# PS2 goes through DRIVE_PS2 because a non-interactive bash unsets an inherited PS1 and PS2.
set -eu

ps1=$1
shift

HOME=$DRIVE_HOME
ENV=
PS1=$ps1
export HOME ENV PS1
if [ -n "${DRIVE_PS2+set}" ]; then
  PS2=$DRIVE_PS2
  export PS2
fi
cd "$DRIVE_CWD"

{
  for line in ${1+"$@"}; do
    printf '%s\n' "$line"
  done
  printf 'exit\n'
} | eval "${LAB_SHELL:-sh} ${DRIVE_FLAGS-} -i" 2>&1
