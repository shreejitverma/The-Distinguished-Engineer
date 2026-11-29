#!/usr/bin/env zsh
# dump.zsh DIR MODE [ARG...]: exercise compinit, its dump file and compaudit in a fresh shell.
# DIR holds fp/ (files _ta, _tb, ...) and the dump file; fp2/ is created here.
# MODE run: run `compinit -d DIR/dump ARG...`, then report what it left behind.
# MODE audit: run `compaudit DIR/fp` and report its status and output.
# MODE early: call compdef before compinit has defined it.
# MODE late: add a directory to fpath after compinit and report whether its #compdef was registered.
# MODE alias: after compinit, define commands with compdef and report the resulting tables.
# Each invocation is a separate process, so it models a new interactive shell reading the dump.
emulate -L zsh
setopt extendedglob

dir=$1 mode=$2
shift 2
[[ -d $dir/fp ]] || {
  print -u2 "dump.zsh: $dir/fp is not a directory"
  exit 64
}

# compinit looks up compaudit, compdump and compinstall through fpath. They go in a second, always
# secure directory (fp2) as symlinks, so a test can make fp insecure without losing them, and the
# dump header (which counts only files whose names begin with an underscore) counts only fp.
mkdir -p "$dir/fp2"
for f in compinit compaudit compdump compinstall; do
  src=(${^fpath}/$f(N[1]))
  (($#src)) || {
    print -u2 "dump.zsh: $f not found in fpath"
    exit 69
  }
  ln -sf "$src[1]" "$dir/fp2/$f"
done
fpath=("$dir/fp" "$dir/fp2")
autoload -Uz compinit compaudit

report() {
  local first=-
  [[ -f $dir/dump ]] && read -r first <"$dir/dump"
  print -r -- "header=$first"
  print -r -- "dumpfile=$([[ -f $dir/dump ]] && print present || print absent)"
  local -a keys=(${(ok)${(k)_comps}})
  keys=(${(M)keys:#t*})
  print -r -- "comps=${(j:,:)keys}"
  print -r -- "fpath=${${(j:,:)fpath}//$dir/DIR}"
}

case $mode in
  run)
    compinit -d "$dir/dump" "$@" 2>"$dir/err"
    print -r -- "status=$?"
    print -r -- "stderr_lines=$(wc -l <"$dir/err" | tr -d ' ')"
    report
    ;;
  audit)
    out=$(compaudit "$dir/fp" 2>&1)
    print -r -- "status=$?"
    print -r -- "output=${out//$dir/DIR}"
    ;;
  early)
    out=$(compdef _ta tx 2>&1)
    print -r -- "status=$?"
    [[ $out == *'command not found: compdef' ]] && print -r -- notfound=yes || print -r -- notfound=no
    ;;
  late)
    compinit -d "$dir/dump"
    fpath+=("$dir/fp3")
    print -r -- "te_registered=${+_comps[te]}"
    ;;
  alias)
    compinit -d "$dir/dump"
    compdef _ta tx
    compdef ty=ta
    print -r -- "tx=${_comps[tx]} ty=${_comps[ty]} ty_service=${_services[ty]}"
    ;;
  *)
    print -u2 "dump.zsh: unknown mode $mode"
    exit 64
    ;;
esac
