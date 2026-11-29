#!/bin/sh
# fields.sh DIR: hold a file whose name contains a newline, a space, and a backslash, and show
# how lsof -F prints it. Prints name=NAME-RELATIVE-TO-DIR and the number of -F output lines.
set -eu
dir=$(cd "$1" && pwd -P)
name=$(printf 'a\nb c\\d')
: >"$dir/$name"
exec 3<"$dir/$name"
lsof -a -p "$$" -d 3 -F n | DIR="$dir/" awk '
  /^n/ {
    name = substr($0, 2)
    dir = ENVIRON["DIR"]
    if (index(name, dir) == 1) {
      name = substr(name, length(dir) + 1)
    }
    printf "name=%s\n", name
  }'
lsof -a -p "$$" -d 3 -F pfn | awk 'END { print "output-lines=" NR }'
