#!/bin/sh
# quote.sh: quote words for a later shell reparse.
# Usage: quote.sh ARG...                 print the ARGs as one line a shell reads back as the same ARGs
#        quote.sh --lengths N STRING     quote STRING N times; print "LEVEL LENGTH" for each level
# Example: quote.sh "it's" 'a b'  ->  'it'\''s' 'a b'
# shellcheck source=SCRIPTDIR/quote_lib.sh
. "${0%/*}/quote_lib.sh"
if [ "${1-}" = --lengths ]; then
  levels=$2
  s=$3
  level=1
  while [ "$level" -le "$levels" ]; do
    s=$(sh_quote "$s")
    printf '%s %s\n' "$level" "${#s}"
    level=$((level + 1))
  done
  exit 0
fi
sh_quote_words "$@"
printf '\n'
