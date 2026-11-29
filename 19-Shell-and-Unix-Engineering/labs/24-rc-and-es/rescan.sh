#!/bin/sh
# rescan.sh: the places where a Bourne-family shell re-reads the value of a variable.
# Duff's rc paper (section 28) calls this the reason rc has list-valued variables.
# Usage: rescan.sh MODE [SHELL-WORD...]
#   split   argument counts of $*, "$*", $@ and "$@" over three positional parameters
#   glob    an unquoted value containing a pattern character is matched against file names
#   empty   unquoted and quoted expansion of an empty and of an unset variable
#   eval    the value of a variable is not re-read by a plain expansion, but eval re-reads it
#   ifsenv  an IFS exported into the environment of a new shell (SHELL-WORD... names that shell)
count() {
  printf '%s' "$#"
}

mode=${1:?usage: rescan.sh MODE [SHELL-WORD...]}
case $mode in
  split)
    set -- 'a b' c 'd e'
    # shellcheck disable=SC2048,SC2068,SC2086,SC2248 # the unquoted forms are the subject of this probe
    star=$(count $*)
    qstar=$(count "$*")
    # shellcheck disable=SC2068,SC2086,SC2248 # the unquoted form is the subject of this probe
    at=$(count $@)
    qat=$(count "$@")
    printf 'star=%s qstar=%s at=%s qat=%s\n' "$star" "$qstar" "$at" "$qat"
    ;;
  glob)
    dir=$(mktemp -d) || exit 1
    cd "$dir" || exit 1
    : >a.txt
    : >b.txt
    x='*.txt'
    # shellcheck disable=SC2086,SC2248 # the unquoted expansion is the subject of this probe
    set -- $x
    unquoted=$#:$*
    set -- "$x"
    printf 'unquoted=%s quoted=%s\n' "$unquoted" "$*"
    cd / || exit 1
    rm -rf "$dir"
    ;;
  empty)
    e=
    unset u
    # shellcheck disable=SC2086,SC2248 # the unquoted expansion is the subject of this probe
    set -- $e
    eu=$#
    set -- "$e"
    eq=$#
    # shellcheck disable=SC2086,SC2154,SC2248 # u is deliberately unset and expanded unquoted
    set -- $u
    uu=$#
    set -- "$u"
    printf 'empty-unquoted=%s empty-quoted=%s unset-unquoted=%s unset-quoted=%s\n' "$eu" "$eq" "$uu" "$#"
    ;;
  eval)
    # shellcheck disable=SC2016 # the single-quoted dollar sign is the point
    x='$y'
    # shellcheck disable=SC2034 # y is read only through the eval below
    y=Doody
    # shellcheck disable=SC2086,SC2248 # the unquoted expansion is the subject of this probe
    set -- Howdy, $x
    plain=$*
    # shellcheck disable=SC2086,SC2248 # the unquoted expansion is the subject of this probe
    eval set -- Howdy, $x
    evaled=$*
    printf 'plain=%s evaled=%s\n' "$plain" "$evaled"
    ;;
  ifsenv)
    shift
    # shellcheck disable=SC2016 # these expansions belong to the shell under test
    env IFS=: "$@" -c '[ -z "${ZSH_VERSION-}" ] || setopt shwordsplit; x=a:b; set -- $x; echo "fields=$#"'
    ;;
  *)
    echo "rescan.sh: unknown mode: $mode" >&2
    exit 2
    ;;
esac
