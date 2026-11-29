#!/usr/bin/env zsh
# style.zsh CASE: show how zstyle picks a value, with no terminal and no completion widget involved.
# CASE order: the most specific pattern wins whatever the definition order.
# CASE tie: of two equally specific patterns the one defined first wins.
# CASE dynamic: `zstyle -e` re-evaluates its code on every lookup.
emulate -L zsh
case $1 in
  order)
    zstyle ':completion:*' verbose yes
    zstyle ':completion:*:*:kill:*:*' verbose no
    zstyle ':completion:*:*:kill:*:jobs' verbose maybe
    zstyle -s ':completion::complete:ls:argument-1:files' verbose v1
    zstyle -s ':completion::complete:kill:argument-1:processes' verbose v2
    zstyle -s ':completion::complete:kill:argument-1:jobs' verbose v3
    print -r -- "ls=$v1 kill_processes=$v2 kill_jobs=$v3"
    ;;
  tie)
    zstyle ':t:a*:z' pick first
    zstyle ':t:*b:z' pick second
    zstyle -s ':t:ab:z' pick v
    print -r -- "pick=$v"
    ;;
  dynamic)
    integer n=0
    zstyle -e ':lab:*' counter 'reply=($(( ++n )))'
    zstyle -s ':lab:x' counter a
    zstyle -s ':lab:x' counter b
    zstyle -s ':lab:x' counter c
    print -r -- "lookups=$a,$b,$c n=$n"
    ;;
  *)
    print -u2 "style.zsh: unknown case $1"
    exit 64
    ;;
esac
