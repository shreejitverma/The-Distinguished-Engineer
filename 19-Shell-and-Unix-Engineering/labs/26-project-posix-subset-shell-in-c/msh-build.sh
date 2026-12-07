#!/bin/sh
# msh-build.sh: compile msh.c and labtool.c into the directory given as the first argument.
# Prints the two paths on success. A missing or failing C compiler is an error, never a skip.
# Usage: msh-build.sh OUTDIR
set -eu
here=$(cd "$(dirname "$0")" && pwd)
out=${1:?usage: msh-build.sh OUTDIR}
mkdir -p "$out"
"${CC:-cc}" -std=c99 -O1 -Wall -Wextra -Werror -o "$out/msh" "$here/msh.c"
"${CC:-cc}" -std=c99 -O1 -Wall -Wextra -Werror -o "$out/labtool" "$here/labtool.c"
printf '%s\n%s\n' "$out/msh" "$out/labtool"
