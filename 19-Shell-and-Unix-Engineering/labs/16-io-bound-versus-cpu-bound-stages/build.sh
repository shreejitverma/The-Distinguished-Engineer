#!/bin/sh
# build.sh DIR: compile iotool.c into DIR/iotool with ${CC:-cc} and print the binary path.
# DIR must already exist; nothing is removed.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
dir=${1:?usage: build.sh DIR}
test -d "$dir" || {
  echo "build.sh: $dir is not a directory" >&2
  exit 2
}
"${CC:-cc}" -O2 -Wall -Wextra -Werror -o "$dir/iotool" "$here/iotool.c"
printf '%s\n' "$dir/iotool"
