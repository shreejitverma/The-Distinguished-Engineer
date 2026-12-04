#!/usr/bin/env zsh
# pty.zsh KEYS...: run an interactive zsh with the completion system inside a pseudo-terminal,
# type each KEYS argument into it, and print the file the completion functions wrote.
# Control-K (octal 013) is bound to a widget that records BUFFER and CURSOR, so the caller ends
# every probe with it; the script waits until it has seen one BUF line per Control-K typed.
# Environment: LABTMP (scratch directory), LABSTYLE (ci, tag-fruit, tag-veg-only, tag-veg-first, none), LABBASH (non-empty to load
# the bash completion shim). Every wait is bounded; the pty child is killed with `zpty -d`.
emulate -L zsh
setopt extendedglob
zmodload zsh/zpty zsh/zselect || exit 70

{ [ -n "${LABTMP-}" ] && [ -d "$LABTMP" ]; } || {
  print -u2 "pty.zsh: LABTMP must name a directory"
  exit 64
}
export LABOUT=$LABTMP/out.txt HOME=$LABTMP TERM=xterm LABTMP LABDIR
export LABSTYLE=${LABSTYLE-none} LABBASH=${LABBASH-}
: >"$LABOUT"

typeset -i want=0 i n
for arg; do
  markers=${arg//[^$'\013']/}
  want+=${#markers}
done

drain() {
  while zpty -r -t lab >/dev/null; do
    :
  done
}

# Poll until `grep -c` of PATTERN in the output reaches COUNT, for at most SECS seconds.
waitfor() {
  local pattern=$1 count=$2 secs=$3 got
  for ((i = 0; i < secs * 10; i++)); do
    drain
    got=$(grep -c -- "$pattern" "$LABOUT")
    ((got >= count)) && return 0
    zselect -t 10
  done
  return 1
}

zpty -b lab zsh -f -i
zpty -w lab "source $LABDIR/session.zsh"
if ! waitfor '^READY$' 1 30; then
  zpty -d lab
  print -u2 "pty.zsh: session did not become ready"
  exit 1
fi
for arg; do
  zpty -wn lab "$arg"
done
if ! waitfor '^BUF\[' $want 20; then
  zpty -d lab
  print -u2 "pty.zsh: saw fewer than $want BUF lines"
  cat "$LABOUT"
  exit 1
fi
zpty -d lab
cat "$LABOUT"
