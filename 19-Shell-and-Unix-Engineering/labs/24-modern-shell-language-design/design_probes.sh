#!/bin/sh
# design_probes: five facts about the POSIX shell data and error model that modern shell languages redesign.
# The lab runs only POSIX-family shells; the modern shells are described in the note from their documentation.
# Usage: design_probes.sh list | empty | records | errexit | pipe | types
# Output is one line per mode, stable enough for the tests to compare exactly.

unset IFS
nl='
'
mode=${1:?mode}

case $mode in
  list)
    # The only real list in POSIX sh is the positional parameters; a string encoding of a list loses structure.
    set -- 'a b' '' 'c d'
    real=$#
    encoded=$(printf '%s ' "$@")
    # shellcheck disable=SC2086,SC2248 # field splitting of the encoded string is the probe
    set -- $encoded
    printf 'list=%d string=%d\n' "$real" "$#"
    ;;

  empty)
    # An unquoted empty expansion is zero words, a quoted one is one empty word, "$@" with no
    # positionals is zero words and "$*" with none is one empty word.
    e=
    # shellcheck disable=SC2086,SC2248 # the unquoted expansion is the probe
    set -- $e
    unquoted=$#
    set -- "$e"
    quoted=$#
    set --
    set -- "$@"
    at=$#
    set --
    set -- "$*"
    star=$#
    printf 'unquoted=%d quoted=%d at=%d star=%d\n' "$unquoted" "$quoted" "$at" "$star"
    ;;

  records)
    # A newline-framed text stream cannot carry a file name that contains a newline; argv and NUL framing can.
    d=$(mktemp -d "${TMPDIR:-.}/probe.XXXXXX") || exit 1
    : >"$d/plain"
    : >"$d/two${nl}lines"
    (
      cd "$d" || exit 1
      set -- ./*
      argv=$#
      lines=$(printf '%s\n' ./* | {
        n=0
        while IFS= read -r _; do
          n=$((n + 1))
        done
        echo "$n"
      })
      nul=$(printf '%s\0' ./* | tr -cd '\0' | wc -c | tr -d ' ')
      printf 'argv=%d lines=%s nul=%s\n' "$argv" "$lines" "$nul"
    )
    rm -rf "$d"
    ;;

  errexit)
    # set -e is ignored inside a function called as an if condition, so the failed command is silently skipped.
    plain=$(
      set -e
      f() {
        false
        printf 'reached '
      }
      f
      printf after
    )
    cond=$(
      set -e
      f() {
        false
        printf 'reached '
      }
      # shellcheck disable=SC2310 # the suppression of set -e in a condition is the probe
      if f; then printf 'yes '; fi
      printf after
    )
    printf 'plain=[%s] cond=[%s]\n' "$plain" "$cond"
    ;;

  pipe)
    # Without pipefail a pipeline carries one status; POSIX.1-2024 added pipefail, older shells lack it.
    false | true
    plain=$?
    # shellcheck disable=SC3040 # pipefail is probed first; shells without it take the else branch
    if (set -o pipefail) 2>/dev/null; then
      # shellcheck disable=SC3040 # reached only when the probe above succeeded
      set -o pipefail
      false | true
      strict=$?
    else
      strict=unsupported
    fi
    printf 'plain=%d pipefail=%s\n' "$plain" "$strict"
    ;;

  types)
    # A shell value has no type; the operator picks one: -eq reads numbers, = compares strings.
    a=007
    b=7
    [ "$a" -eq "$b" ]
    numeric=$?
    [ "$a" = "$b" ]
    string=$?
    printf 'numeric=%d string=%d\n' "$numeric" "$string"
    ;;

  *)
    echo "design_probes: unknown mode $mode" >&2
    exit 2
    ;;
esac
