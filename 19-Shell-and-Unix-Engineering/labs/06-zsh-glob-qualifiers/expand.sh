#!/bin/sh
# expand.sh DIR PATTERN [SETUP]: print what PATTERN expands to inside DIR, one word per line.
# PATTERN is data, not syntax of this script: it reaches the shell only through `eval`,
# so a shell that cannot parse a zsh glob qualifier fails here, at run time, with its own diagnostic.
# SETUP, when given, is shell code evaluated first (for example a function an `+func` qualifier calls).
# Words are printed one per line with `printf`, so an empty expansion prints nothing at all.
# Example: expand.sh /some/dir 'k*(.OL[1])'  ->  the largest regular file whose name starts with k
cd "$1" || exit 9
pattern=$2
if [ "$#" -ge 3 ]; then
  eval "$3"
fi
eval "set -- $pattern" || exit "$?"
for word in "$@"; do
  printf '%s\n' "$word"
done
