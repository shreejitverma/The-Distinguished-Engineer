#!/bin/sh
# expand.sh VALUE DIR: print the words an unquoted expansion of VALUE produces inside DIR.
# Nushell never splits or globs the value of a variable; a POSIX shell does both.
cd "$2" || exit 1
value=$1
# shellcheck disable=SC2086,SC2248 # the unquoted expansion is the behavior under test
set -- $value
printf '%d:' "$#"
if [ "$#" -gt 0 ]; then
  printf '<%s>' "$@"
fi
printf '\n'
