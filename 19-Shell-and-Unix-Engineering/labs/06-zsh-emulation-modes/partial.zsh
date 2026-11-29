# shellcheck shell=bash
# Plain emulate changes only the options flagged as relevant to emulation; -R resets all of them.
emulate -R zsh
# flag OPTION: set REPLY to on or off for a shell option.
flag() { if [[ -o $1 ]]; then REPLY=on; else REPLY=off; fi; }
# report LABEL: print PROMPT_PERCENT and SH_WORD_SPLIT.
report() {
  local pp
  flag promptpercent
  pp=$REPLY
  flag shwordsplit
  echo "$1: promptpercent=$pp shwordsplit=$REPLY"
}
setopt promptpercent
report "start"
emulate sh
report "after emulate sh"
emulate -R sh
report "after emulate -R sh"
