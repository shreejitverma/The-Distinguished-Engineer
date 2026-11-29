# shellcheck shell=bash
# emulate -L is local to the function; plain emulate leaks into the caller.
emulate -R zsh
# flag OPTION: set REPLY to on or off for a shell option.
flag() { if [[ -o $1 ]]; then REPLY=on; else REPLY=off; fi; }
# report LABEL: print the current mode and SH_WORD_SPLIT.
report() {
  local mode
  mode=$(emulate)
  flag shwordsplit
  echo "$1: mode=$mode shwordsplit=$REPLY"
}
scoped() { emulate -L sh; }
leaky() { emulate sh; }
report "start"
scoped
report "after emulate -L sh in a function"
leaky
report "after emulate sh in a function"
