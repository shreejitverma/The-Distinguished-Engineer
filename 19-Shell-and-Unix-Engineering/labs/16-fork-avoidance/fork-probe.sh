#!/bin/sh
# fork-probe: count the processes a shell construct starts, and show where a construct runs.
# Usage:
#   fork-probe.sh count VARIANT N   run VARIANT N times with logging stubs in front of PATH, print the execs
#   fork-probe.sh run VARIANT N     the same loop with no stubs (this is what hyperfine times)
#   fork-probe.sh where KIND        print whether KIND ran in this shell's process or in a forked child
#   fork-probe.sh edge              compare basename and dirname with the forkless fa-lib.sh versions
# VARIANT is one of: noop, basename-ext, basename-pe, dirname-ext, dirname-pe, arith-ext, arith-pe,
#   field-ext, field-pe, line-ext, line-read, builtins (all of them), and, for count only, batch-each, batch-xargs,
#   batch-xargs-n5, batch-find-plus, batch-find-semi.
# KIND is one of: group, subshell, cmdsub, funsub, pipelast, lastpipe.
mode=${1:?mode}
here=${0%/*}

# A private scratch directory, removed on exit. The trap is set at top level because zsh runs an
# EXIT trap that is set inside a function when that function returns.
work=$(mktemp -d "${TMPDIR:-/tmp}/fork-probe.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
printf 'first line\nsecond line\nthird line\n' >"$work/lines"

# find_real NAME: print the first executable NAME on PATH, without field splitting (zsh does not split).
find_real() {
  _rest=$PATH:
  while [ -n "$_rest" ]; do
    _dir=${_rest%%:*}
    _rest=${_rest#*:}
    [ -n "$_dir" ] || _dir=.
    if [ -x "$_dir/$1" ] && [ ! -d "$_dir/$1" ]; then
      printf '%s\n' "$_dir/$1"
      return 0
    fi
  done
  return 1
}

# make_stubs: in $work/bin, one logging wrapper per utility the variants call, plus fa-tool.
# A wrapper appends the utility's name to $FA_LOG and execs the real utility, so the log has one
# line per process the shell started through a PATH search. A builtin never reaches the wrapper.
make_stubs() {
  mkdir "$work/bin" || exit 1
  FA_LOG=$work/log
  export FA_LOG
  : >"$FA_LOG"
  for _u in basename dirname expr cut head '[' test echo true pwd; do
    _real=$(find_real "$_u") || {
      printf 'fork-probe: no %s on PATH\n' "$_u" >&2
      exit 1
    }
    # shellcheck disable=SC2016 # the stub's variables expand when the stub runs, not here
    printf '#!/bin/sh\nprintf "%%s\\n" "%s" >>"$FA_LOG"\nexec "%s" "$@"\n' "$_u" "$_real" >"$work/bin/$_u"
    chmod +x "$work/bin/$_u"
  done
  # fa-tool stands for any external command a loop would run once per item: it logs its argument count.
  # shellcheck disable=SC2016 # the stub's variables expand when the stub runs, not here
  printf '#!/bin/sh\nprintf "fa-tool %%s\\n" "$#" >>"$FA_LOG"\n' >"$work/bin/fa-tool"
  chmod +x "$work/bin/fa-tool"
  PATH=$work/bin:$PATH
  export PATH
}

# step VARIANT I: one iteration of a per-item variant; leaves its value in r.
step() {
  p=/usr/local/lib/lib$2.so
  # shellcheck disable=SC2003 # expr is the external utility the arith-ext variant measures
  case $1 in
    noop) r=x ;;
    basename-ext) r=$(basename "$p") ;;
    basename-pe) r=${p##*/} ;;
    dirname-ext) r=$(dirname "$p") ;;
    dirname-pe) r=${p%/*} ;;
    arith-ext) r=$(expr "$2" + 1) ;;
    arith-pe) r=$(($2 + 1)) ;;
    field-ext) r=$(printf '%s\n' "a:b$2:c" | cut -d: -f2) ;;
    field-pe)
      r=a:b$2:c
      r=${r#*:}
      r=${r%%:*}
      ;;
    line-ext) r=$(head -n 1 "$work/lines") ;;
    line-read) IFS= read -r r <"$work/lines" ;;
    builtins)
      [ -n "$2" ]
      test -n "$2"
      echo "$2" >/dev/null
      true
      pwd >/dev/null
      r=ok
      ;;
    *) return 2 ;;
  esac
}

# whole VARIANT N: a batch variant, which replaces the per-item loop by one pipeline or one find.
whole() {
  case $1 in
    batch-each)
      i=0
      while [ "$i" -lt "$2" ]; do
        i=$((i + 1))
        fa-tool "item$i"
      done
      ;;
    batch-xargs | batch-xargs-n5)
      {
        i=0
        while [ "$i" -lt "$2" ]; do
          i=$((i + 1))
          printf 'item%d\n' "$i"
        done
      } | if [ "$1" = batch-xargs ]; then xargs fa-tool; else xargs -n 5 fa-tool; fi
      ;;
    batch-find-plus) find "$work/files" -type f -exec fa-tool {} + ;;
    batch-find-semi) find "$work/files" -type f -exec fa-tool {} \; ;;
    *) return 2 ;;
  esac
}

case $mode in
  count | run)
    variant=${2:?variant}
    n=${3:?n}
    case $variant in
      batch-find-*)
        mkdir "$work/files"
        i=0
        while [ "$i" -lt "$n" ]; do
          i=$((i + 1))
          : >"$work/files/f$i"
        done
        ;;
      *) ;;
    esac
    if [ "$mode" = count ]; then
      make_stubs
    fi
    result=-
    case $variant in
      batch-*)
        [ "$mode" = count ] || exit 2
        whole "$variant" "$n" || exit 2
        ;;
      *)
        total=0
        i=0
        while [ "$i" -lt "$n" ]; do
          i=$((i + 1))
          step "$variant" "$i" || exit 2
          total=$((total + ${#r}))
        done
        result=$total:$r
        ;;
    esac
    if [ "$mode" = run ]; then
      printf 'variant=%s n=%s result=%s\n' "$variant" "$n" "$result"
      exit 0
    fi
    execs=0
    args=0
    while read -r name argc; do
      execs=$((execs + 1))
      if [ "$name" = fa-tool ]; then
        args=$((args + argc))
      fi
    done <"$FA_LOG"
    printf 'variant=%s n=%s execs=%s args=%s result=%s\n' "$variant" "$n" "$execs" "$args" "$result"
    ;;
  where)
    kind=${2:?kind}
    helper=$here/ppid-helper.sh
    out=$work/ppid
    : >"$out"
    # shellcheck disable=SC2034 # the substitution's value is not needed, only the process it starts
    case $kind in
      group) {
        "$helper" "$out"
        true
      } ;;
      subshell) (
        "$helper" "$out"
        true
      ) ;;
      cmdsub) x=$(
        "$helper" "$out"
        true
      ) ;;
      funsub) eval 'x=${ "$helper" "$out"; true; }' ;;
      pipelast) true | {
        "$helper" "$out"
        true
      } ;;
      lastpipe)
        eval 'shopt -s lastpipe'
        true | {
          "$helper" "$out"
          true
        }
        ;;
      *) exit 2 ;;
    esac
    got=
    read -r got <"$out"
    if [ -z "$got" ]; then
      where=none
    elif [ "$got" = "$$" ]; then
      where=same
    else
      where=other
    fi
    printf 'kind=%s parent=%s\n' "$kind" "$where"
    ;;
  edge)
    # shellcheck source=SCRIPTDIR/fa-lib.sh
    . "$here/fa-lib.sh"
    checked=0
    bad=0
    # check STRING [SUFFIX]: compare the real utilities with the forkless functions and the naive expansions.
    check() {
      if [ "$#" -ge 2 ]; then
        ub=$(basename -- "$1" "$2")
        fa_basename "$1" "$2"
      else
        ub=$(basename -- "$1")
        fa_basename "$1"
      fi
      fb=$REPLY
      ud=$(dirname -- "$1")
      fa_dirname "$1"
      fd=$REPLY
      nb=${1##*/}
      nd=${1%/*}
      printf 'input=<%s> suffix=<%s> basename=<%s> fa=<%s> naive=<%s> dirname=<%s> fa=<%s> naive=<%s>\n' \
        "$1" "${2-}" "$ub" "$fb" "$nb" "$ud" "$fd" "$nd"
      checked=$((checked + 1))
      if [ "$ub" != "$fb" ] || [ "$ud" != "$fd" ]; then
        bad=$((bad + 1))
        printf 'MISMATCH input=<%s>\n' "$1"
      fi
    }
    for s in a/b/c.txt a/b/ a//b /a /a/b/// a / /// a/ . .. ./x 'a b/c d' -x a/b.c.d .txt /a/.txt; do
      check "$s"
    done
    check a/b/c.txt .txt
    check .txt .txt
    check c.txt xt
    check c.txt .md
    check abc abc
    check a/b.txt/ .txt
    printf 'checked=%s mismatches=%s\n' "$checked" "$bad"
    ;;
  *)
    printf 'fork-probe: unknown mode %s\n' "$mode" >&2
    exit 2
    ;;
esac
