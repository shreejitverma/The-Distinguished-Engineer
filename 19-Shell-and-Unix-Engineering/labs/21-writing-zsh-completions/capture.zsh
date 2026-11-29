#!/usr/bin/env zsh
# capture.zsh [-z ZSTYLE_CODE] WORKDIR FUNCDIR LINE...
#
# Drive a real interactive zsh on a pseudo-terminal (zsh/zpty), load compinit with FUNCDIR
# first on fpath, press TAB after each LINE, and print what the completion system offered.
# A function named compadd shadows the builtin and logs, for every call, the context string
# and the matches that pass the current word (compadd -O stores them without inserting).
# The log, not the screen, is parsed, so no terminal escape sequences are involved.
#
# Output per LINE:
#   CASE <line>
#   MATCH <curcontext> <word>          (one per distinct word per context, sorted)
# Under zsh --emulate sh there is no fpath array and zstyle is not loaded (see the bats file), so a
# completion script re-executes itself in native mode first.
if [[ $(emulate) != zsh ]]; then
  exec zsh -f "$ZSH_ARGZERO" "$@"
fi
emulate zsh
setopt no_unset

zcode=
if [[ ${1-} == -z ]]; then
  zcode=$2
  shift 2
fi
(($# >= 3)) || {
  print -u2 'usage: capture.zsh [-z CODE] WORKDIR FUNCDIR LINE...'
  exit 2
}
work=${1:A}
funcdir=${2:A}
shift 2
mkdir -p $work/zd $work/cwd
: >$work/cwd/a.c
: >$work/cwd/b.h
mkdir -p $work/cwd/sub
log=$work/log
ready=$work/ready
rm -f $ready
: >$log

cat >$work/zd/.zshrc <<RC
PS1='> '
fpath=($funcdir \$fpath)
autoload -Uz compinit
compinit -u -d $work/zd/.zcompdump
zstyle ':completion:*' menu no
zstyle ':completion:*' completer _complete
$zcode
compadd() {
  local -a m
  builtin compadd -O m "\$@"
  print -r -- "\${curcontext}	\${(j: :)m}" >>$log
  builtin compadd "\$@"
}
_lab_complete() {
  _main_complete "\$@"
  local r=\$?
  print "STATUS \$r \${compstate[nmatches]}" >>$log
  return \$r
}
zle -C lab-complete complete-word _lab_complete
bindkey '^I' lab-complete
: >$ready
RC

zmodload zsh/zpty || exit 3
export ZDOTDIR=$work/zd TERM=xterm
cd $work/cwd
zpty -b zshc 'zsh -d -i' || exit 3

# Wait for the rc to finish, then for the first prompt, so that no TAB arrives as typeahead
# (zle does not attempt completion while input is pending).
integer i
for i in {1..100}; do
  [[ -e $ready ]] && break
  sleep 0.1
done
[[ -e $ready ]] || {
  print -u2 'capture: child never became ready'
  zpty -d zshc
  exit 4
}
acc=
for i in {1..100}; do
  zpty -r -t zshc out && acc+=$out
  [[ $acc == *'> '* ]] && break
  sleep 0.1
done

for line in "$@"; do
  : >$log
  zpty -n -w zshc "$line"$'\t'
  for i in {1..100}; do
    grep -q '^STATUS ' $log && break
    sleep 0.1
  done
  grep -q '^STATUS ' $log || {
    print -u2 "capture: no completion result for: $line"
    zpty -d zshc
    exit 5
  }
  print -r -- "CASE $line"
  typeset -a found
  found=()
  while IFS=$'\t' read -r ctx words; do
    [[ $ctx == STATUS* ]] && continue
    for w in ${(z)words}; do
      found+=("MATCH $ctx $w")
    done
  done <$log
  (($#found)) && print -rl -- ${(ou)found}
  # Clear the line, then drain the terminal until it has been quiet for 0.3 s.
  zpty -n -w zshc $'\x15'
  integer quiet=0
  while ((quiet < 3)); do
    sleep 0.1
    if zpty -r -t zshc out; then quiet=0; else quiet+=1; fi
  done
done
zpty -d zshc
