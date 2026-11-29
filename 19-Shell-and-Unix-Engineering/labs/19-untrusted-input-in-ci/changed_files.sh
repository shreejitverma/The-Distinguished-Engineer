#!/bin/sh
# changed_files.sh MODE DIR: count the regular files under DIR three ways.
#   lines  one name per line from find, as in "for f in $(find ...)" or "git diff --name-only"
#   exec   find -exec ... {} + so the shell never re-parses a name
#   xargs  find -print0 | xargs -0 (-print0 and -0 are in POSIX.1-2024)
set -eu
if [ "$#" -ne 2 ]; then
  echo "usage: changed_files.sh MODE DIR" >&2
  exit 2
fi
case $1 in
  lines)
    find "$2" -type f | wc -l | tr -d ' '
    ;;
  exec)
    find "$2" -type f -exec sh -c 'for f; do printf x; done' sh {} + | wc -c | tr -d ' '
    ;;
  xargs)
    find "$2" -type f -print0 | xargs -0 sh -c 'for f; do printf x; done' sh | wc -c | tr -d ' '
    ;;
  *)
    echo "changed_files: unknown mode $1" >&2
    exit 2
    ;;
esac
