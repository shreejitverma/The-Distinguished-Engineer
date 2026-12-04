# shellcheck shell=bash
# Functions defined inside "emulate sh -c" carry that emulation with them (sticky emulation).
emulate -R zsh
# flag OPTION: set REPLY to on or off for a shell option.
flag() { if [[ -o $1 ]]; then REPLY=on; else REPLY=off; fi; }
unsetopt cshnullglob
# shellcheck disable=SC2016 # this code is for the zsh emulation to evaluate
emulate sh -c 'fni() { setopt cshnullglob; flag cshnullglob; echo "fni: cshnullglob=$REPLY"; }
fno() { fni; flag cshnullglob; echo "fno after fni: cshnullglob=$REPLY"; }
g() { x="a b"; set -- $x; echo "g sees $# fields"; }'
fno
flag cshnullglob
echo "after fno: cshnullglob=$REPLY"
x="1 2 3"
g
m=$(emulate)
echo "after g: mode=$m"
# shellcheck disable=SC2086 # the unquoted expansion is the behavior under test
h() {
  x="a b"
  set -- $x
  echo "h sees $# fields"
}
h
