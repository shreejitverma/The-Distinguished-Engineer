#!/bin/sh
# caps: what a non-interactive shell already knows about history before any command is typed.
# Usage: caps.sh
# Prints one line: fc=yes|no history=yes|no HISTSIZE=... HISTFILE=... SAVEHIST=... HISTFILESIZE=...
# Every value is computed by the shell that runs this script; `unset` means the variable is unset.
if command -v fc >/dev/null 2>&1; then
  has_fc=yes
else
  has_fc=no
fi
if command -v history >/dev/null 2>&1; then
  has_history=yes
else
  has_history=no
fi
printf 'fc=%s history=%s HISTSIZE=%s HISTFILE=%s SAVEHIST=%s HISTFILESIZE=%s\n' \
  "$has_fc" "$has_history" "${HISTSIZE-unset}" "${HISTFILE-unset}" "${SAVEHIST-unset}" "${HISTFILESIZE-unset}"
