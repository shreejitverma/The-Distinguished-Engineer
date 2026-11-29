#!/usr/bin/env zsh
# compinit-probe.zsh MODE DIR [compinit flags...]
#
# Modes:
#   seed DIR      create DIR/fn with _labone (#compdef labone) and _labtwo (#compdef labtwo)
#   add DIR       add _labthree (#compdef labthree) to DIR/fn
#   retarget DIR  rewrite the first line of _labone to "#compdef labone-renamed" (file count unchanged)
#   run DIR ...   run compinit -u -d DIR/dump ... with DIR/fn first on fpath, then report
#   defs DIR      run compinit, then exercise compdef (-n, cmd=service, -d, eval string)
#   audit DIR     run compaudit on DIR/fn and report its status
# Under zsh --emulate sh there is no fpath array and zstyle is not loaded (see the bats file), so a
# completion script re-executes itself in native mode first.
if [[ $(emulate) != zsh ]]; then
  exec zsh -f "$ZSH_ARGZERO" "$@"
fi
emulate zsh
setopt no_unset

(($# >= 2)) || {
  print -u2 'usage: compinit-probe.zsh MODE DIR [flags...]'
  exit 2
}
mode=$1
dir=${2:A}
shift 2

fn=$dir/fn

lab_run() {
  fpath=($fn $fpath)
  autoload -Uz compinit
  compinit -u -d $dir/dump "$@"
}

case $mode in
  seed)
    mkdir -p $fn
    print '#compdef labone\n_message labone' >$fn/_labone
    print '#compdef labtwo\n_message labtwo' >$fn/_labtwo
    ;;
  add)
    print '#compdef labthree\n_message labthree' >$fn/_labthree
    ;;
  retarget)
    print '#compdef labone-renamed\n_message labone' >$fn/_labone
    ;;
  run)
    lab_run "$@"
    [[ -f $dir/dump ]] && {
      IFS= read -r header <$dir/dump
      print -r -- "HEADER ${header//$'\t'/ }"
    } || print 'HEADER none'
    for name in labone labtwo labthree labone-renamed; do
      print -r -- "COMP $name ${_comps[$name]:-none}"
    done
    ;;
  defs)
    lab_run
    compdef _gnu_generic foo
    print -r -- "plain ${_comps[foo]}"
    compdef -n _files foo
    print -r -- "no-overwrite ${_comps[foo]}"
    compdef bar=foo
    print -r -- "service ${_comps[bar]} via ${_services[bar]}"
    compdef '_files -g "*.h"' baz
    print -r -- "eval-string ${_comps[baz]}"
    compdef -d foo
    print -r -- "deleted ${_comps[foo]:-none}"
    ;;
  audit)
    autoload -Uz compaudit
    if compaudit $fn >$dir/audit.out 2>&1; then
      print 'AUDIT clean'
    else
      print "AUDIT insecure: $(<$dir/audit.out)"
    fi
    ;;
  *)
    print -u2 "unknown mode: $mode"
    exit 2
    ;;
esac
