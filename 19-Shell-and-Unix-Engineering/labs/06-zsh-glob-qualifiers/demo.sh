#!/bin/sh
# demo.sh DIR: expand a fixed list of zsh glob qualifier patterns inside the fixture tree DIR
# (built by fixture.sh) and print one line per pattern: the pattern, then each word in angle brackets.
# The patterns are data: they reach the shell only through `eval`, so another shell reports its own failure.
# Example output line: k*(.OL[1]) -> <k1025>
cd "$1" || exit 9
for pattern in \
  'k*(.)' \
  'k*(.OL[1])' \
  'k*(.Lk1)' \
  'm*(om[1])' \
  'a*(n)' \
  '*(-@)' \
  '*(@)' \
  "k*(.e:'(( \${#REPLY} > 2 ))':)" \
  'k0(T)' \
  'nope*(.N)'; do
  eval "set -- $pattern" || exit "$?"
  printf '%s ->' "$pattern"
  for word in "$@"; do
    printf ' <%s>' "$word"
  done
  printf '\n'
done
