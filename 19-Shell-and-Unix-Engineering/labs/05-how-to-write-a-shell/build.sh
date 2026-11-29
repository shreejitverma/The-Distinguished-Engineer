#!/bin/sh
# build.sh SRC OUT: compile the tinysh teaching shell with the platform C compiler, warnings fatal.
set -eu
[ "$#" -eq 2 ] || {
  echo "usage: build.sh SRC OUT" >&2
  exit 2
}
"${CC:-cc}" -O2 -Wall -Wextra -Werror -o "$2" "$1"
