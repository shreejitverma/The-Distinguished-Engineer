#!/bin/sh
# crossgen: the build-tool pattern of bash's Makefile.in. A generator (gen.c) is compiled with
# CC_FOR_BUILD and run here; the table it writes is compiled into the target program (use.c)
# with CC. When CC_FOR_BUILD is unset it defaults to CC, as bash-5.3 configure.ac does for a
# native build ("CC_FOR_BUILD=${CC_FOR_BUILD-'$(CC)'}").
# Usage: crossgen.sh WORKDIR CHAR...   (prints each CHAR's class, from the generated table)
here=$(dirname "$0")
work=${1:?usage: crossgen.sh WORKDIR CHAR...}
shift
mkdir -p "$work" || exit 1
target_cc=${CC:-cc}
build_cc=${CC_FOR_BUILD:-$target_cc}
"$build_cc" -I"$here" -o "$work/gen" "$here/gen.c" || exit 1
"$work/gen" >"$work/syntax_table.h" || exit 1
"$target_cc" -I"$here" -I"$work" -o "$work/use" "$here/use.c" || exit 1
"$work/use" "$@"
