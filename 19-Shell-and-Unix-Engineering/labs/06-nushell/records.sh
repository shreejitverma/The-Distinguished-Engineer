#!/bin/sh
# records.sh MODE DIR: count the files in DIR two ways.
#   lines  serialize the names as newline-separated text and read them back (a text pipeline)
#   glob   iterate the glob directly, one pathname per word (what a Nushell record list preserves)
cd "$2" || exit 1
case $1 in
  lines)
    printf '%s\n' ./* | {
      n=0
      while IFS= read -r _; do
        n=$((n + 1))
      done
      echo "$n"
    }
    ;;
  glob)
    n=0
    for _ in ./*; do
      n=$((n + 1))
    done
    echo "$n"
    ;;
  *)
    echo "usage: records.sh lines|glob DIR" >&2
    exit 2
    ;;
esac
