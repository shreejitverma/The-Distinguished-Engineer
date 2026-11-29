#!/usr/bin/env zsh
# cache-probe.zsh MODE DIR
#
# Exercises the completion cache layer (_store_cache, _retrieve_cache, _cache_invalid) outside a
# completion widget, with use-cache on and cache-path DIR/cache.
#   policy   age a stored cache to 2020-01-01 and report _cache_invalid with and without a cache-policy
#   exec     append a command to a stored cache file, retrieve it, and report whether it ran
#   mode     report the permission bits of the cache directory _store_cache created
#   roundtrip store an array, unset it, retrieve it
# Under zsh --emulate sh there is no fpath array and zstyle is not loaded (see the bats file), so a
# completion script re-executes itself in native mode first.
if [[ $(emulate) != zsh ]]; then
  exec zsh -f "$ZSH_ARGZERO" "$@"
fi
emulate zsh
curcontext=

(( $# == 2 )) || { print -u2 'usage: cache-probe.zsh MODE DIR'; exit 2 }
mode=$1
dir=${2:A}
mkdir -p $dir

autoload -Uz _store_cache _retrieve_cache _cache_invalid
zstyle ':completion:*' use-cache yes
zstyle ':completion:*' cache-path $dir/cache

typeset -ga lab_hosts
lab_hosts=(alpha 'beta gamma' delta)

lab_old_policy() {
  local -a oldp
  oldp=( $1(Nm+7) )
  (( $#oldp ))
}

case $mode in
  policy)
    _store_cache lab-hosts lab_hosts
    touch -t 202001010000 $dir/cache/lab-hosts
    _cache_invalid lab-hosts && print 'no-policy: invalid' || print 'no-policy: valid'
    zstyle ':completion:*' cache-policy lab_old_policy
    _cache_invalid lab-hosts && print 'with-policy: invalid' || print 'with-policy: valid'
    ;;
  exec)
    _store_cache lab-hosts lab_hosts
    print "touch $dir/ran" >>$dir/cache/lab-hosts
    _retrieve_cache lab-hosts
    [[ -e $dir/ran ]] && print 'cache file executed' || print 'cache file inert'
    ;;
  mode)
    _store_cache lab-hosts lab_hosts
    zmodload zsh/stat
    zstat -A st +mode $dir/cache
    print -r -- "cache dir mode $(( [#8] st[1] & 8#7777 ))"
    ;;
  roundtrip)
    _store_cache lab-hosts lab_hosts
    unset lab_hosts
    _retrieve_cache lab-hosts && print "retrieved ${#lab_hosts} elements: ${(j:|:)lab_hosts}"
    ;;
  *)
    print -u2 "unknown mode: $mode"
    exit 2
    ;;
esac
