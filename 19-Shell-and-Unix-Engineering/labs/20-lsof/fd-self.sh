#!/bin/sh
# fd-self.sh DIR: open three descriptors on files in DIR, then ask lsof about this very shell.
# Prints one line per descriptor: fd=N access=A type=T name=NAME-RELATIVE-TO-DIR.
set -eu
dir=$(cd "$1" && pwd -P)
printf 'hello world\n' >"$dir/in"
: >"$dir/out"
: >"$dir/rw"
exec 3<"$dir/in" 4>"$dir/out" 5<>"$dir/rw"
lsof -a -p "$$" -d 3,4,5 -F fatn | DIR="$dir/" awk '
  /^f/ { fd = substr($0, 2) }
  /^a/ { access = substr($0, 2) }
  /^t/ { type = substr($0, 2) }
  /^n/ {
    name = substr($0, 2)
    dir = ENVIRON["DIR"]
    if (index(name, dir) == 1) {
      name = substr(name, length(dir) + 1)
    }
    printf "fd=%s access=%s type=%s name=%s\n", fd, access, type, name
  }' | sort
