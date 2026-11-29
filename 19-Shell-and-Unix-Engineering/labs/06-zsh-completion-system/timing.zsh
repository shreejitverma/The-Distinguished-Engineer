#!/usr/bin/env zsh
# timing.zsh DIR [ARG...]: run `compinit -u -d DIR/dump ARG...` against the real fpath of this
# machine and print the wall time in milliseconds, the number of command entries it registered,
# and the dump header. Used to compare a full scan, a dump hit, and `compinit -C`.
emulate -L zsh
zmodload zsh/datetime
dir=$1
shift
[[ -d $dir ]] || {
  print -u2 "timing.zsh: $dir is not a directory"
  exit 64
}
autoload -Uz compinit
start=$EPOCHREALTIME
compinit -u -d "$dir/dump" "$@"
stop=$EPOCHREALTIME
first=-
[[ -f $dir/dump ]] && read -r first <"$dir/dump"
printf 'ms=%.0f\n' $(((stop - start) * 1000))
print -r -- "comps=${#_comps}"
print -r -- "header=$first"
