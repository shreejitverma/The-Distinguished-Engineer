#!/bin/sh
# expansion-ledger: show what each stage of word expansion does to one value.
# Usage: expansion-ledger.sh DIR   (DIR is an empty scratch directory the script fills)
# Prints one "label: N args: <a> <b>" style line per probe.
cd "$1" || exit 2
: >a.txt
: >b.txt

# show ARG...: print the argument count, then each argument between angle brackets.
show() {
  printf '%d args:' "$#"
  if [ "$#" -gt 0 ]; then
    printf ' <%s>' "$@"
  fi
  printf '\n'
}

# shellcheck disable=SC2016,SC2089 # the value holds literal quotes and a literal $HOME on purpose
v=' x  *.txt  ~ $HOME "q" '
e=''

# shellcheck disable=SC2086,SC2090,SC2248 # the point of the probe is the unquoted expansion
{
  printf 'unquoted: '
  show $v
  printf 'quoted: '
  show "$v"
  printf 'empty-unquoted: '
  show $e
  printf 'empty-quoted: '
  show "$e"
}

n=$(printf 'a\n\n\nb\n\n\n')
flat=$(printf '%s' "$n" | tr '\n' /)
printf 'cmdsub: <%s>\n' "$flat"

# The nine cells of the POSIX 2.6.2 table that matter: unset u, null d.
d=''
unset u
printf 'defaults: u:-<%s> u-<%s> d:-<%s> d-<%s> d:+<%s> d+<%s> u+<%s>\n' \
  "${u:-D}" "${u-D}" "${d:-D}" "${d-D}" "${d:+P}" "${d+P}" "${u+P}"

x=7
printf 'arith: %s %s\n' "$((1 + 2))" "$((x * 2))"
