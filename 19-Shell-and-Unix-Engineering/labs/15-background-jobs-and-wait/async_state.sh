#!/bin/sh
# async_state.sh MODE DIR VICTIM INFILE: show what an exec'd child inherits when it is started with `&`.
# The script first makes its own standard input the regular file INFILE, so a child that reports
# "stdin=devnull" got that from the shell and not from the harness.
#   list      one child per line: asynchronous, foreground control, asynchronous with an explicit
#             `< INFILE`, and asynchronous inside a `{ ...; }` group
#   pipeline  an asynchronous two-stage pipeline: stage 1 and stage 2 each report their own state
# Each line is `label: stdin=... int=... quit=... term=...` as written by `bgvictim probe`.
# Example: async_state.sh list DIR ./bgvictim in.txt
#   async: stdin=devnull int=ignored quit=ignored term=default
#   foreground: stdin=other int=default quit=default term=default
mode=$1
dir=$2
victim=$3
infile=$4

exec <"$infile"

show() {
  state=$(cat "$dir/$2") || return 1
  printf '%s: %s\n' "$1" "$state"
}

case $mode in
  list)
    "$victim" probe "$dir/async" &
    wait "$!"
    "$victim" probe "$dir/fg"
    "$victim" probe "$dir/redir" <"$infile" &
    wait "$!"
    {
      "$victim" probe "$dir/group"
    } &
    wait "$!"
    show async async || exit 1
    show foreground fg || exit 1
    show async-redirected redir || exit 1
    show async-group group
    ;;
  pipeline)
    # shellcheck disable=SC2312 # each stage records its own state; neither status is the point
    "$victim" probe "$dir/s1" | "$victim" probe "$dir/s2" &
    wait
    show stage1 s1 || exit 1
    show stage2 s2
    ;;
  *)
    printf 'async_state.sh: unknown mode %s\n' "$mode" >&2
    exit 2
    ;;
esac
