#!/bin/sh
# miniconf: a miniature of what bash's configure does with the C compiler.
# It probes with ${CC:-cc} (link a program that calls NAME; compile and run a program that prints
# sizeof(int)), then writes config.h from config.h.in by substituting each "#undef NAME" line,
# the job config.status does in bash's build (bash-5.3 configure, config.status).
# With -C the results go into config.cache, a shell script of assignments that a later -C run sources instead of probing.
# Usage: miniconf.sh [-C] OUTDIR
# Prints one line per probe: "checking NAME... yes|no|cached", then "wrote OUTDIR/config.h".
here=$(dirname "$0")
use_cache=no
if [ "${1-}" = -C ]; then
  use_cache=yes
  shift
fi
out=${1:?usage: miniconf.sh [-C] OUTDIR}
mkdir -p "$out" || exit 1
cc=${CC:-cc}
cache=$out/config.cache
if [ "$use_cache" = yes ] && [ -f "$cache" ]; then
  # shellcheck disable=SC1090 # the cache is generated at run time
  . "$cache"
fi

# check_func NAME: set cv_func_NAME to yes when a program calling NAME links, as AC_CHECK_FUNC does.
check_func() {
  eval "cached=\${cv_func_$1-}"
  if [ -n "$cached" ]; then
    echo "checking $1... cached"
    return 0
  fi
  {
    printf 'char %s(void);\n' "$1"
    printf 'int main(void) { return %s(); }\n' "$1"
  } >"$out/conftest.c"
  if "$cc" -o "$out/conftest" "$out/conftest.c" >"$out/conftest.log" 2>&1; then
    eval "cv_func_$1=yes"
  else
    eval "cv_func_$1=no"
  fi
  eval "echo \"checking $1... \$cv_func_$1\""
}

# check_sizeof_int: set cv_sizeof_int by compiling and running a program, as AC_CHECK_SIZEOF does.
check_sizeof_int() {
  if [ -n "${cv_sizeof_int-}" ]; then
    echo "checking size of int... cached"
    return 0
  fi
  cat >"$out/conftest.c" <<'EOC'
#include <stdio.h>
int main(void) { printf("%d\n", (int)sizeof(int)); return 0; }
EOC
  "$cc" -o "$out/conftest" "$out/conftest.c" >"$out/conftest.log" 2>&1 || exit 1
  cv_sizeof_int=$("$out/conftest") || exit 1
  echo "checking size of int... $cv_sizeof_int"
}

check_func getpid
check_func no_such_function_xyz
check_sizeof_int

# shellcheck disable=SC2154 # cv_func_getpid and cv_func_no_such_function_xyz are assigned by check_func through eval
# With -C save the results (bash's configure caches nothing unless asked), then substitute
# them into the template.
if [ "$use_cache" = yes ]; then
  {
    echo "cv_func_getpid=$cv_func_getpid"
    echo "cv_func_no_such_function_xyz=$cv_func_no_such_function_xyz"
    echo "cv_sizeof_int=$cv_sizeof_int"
  } >"$cache"
fi
while IFS= read -r line; do
  case $line in
    "#undef HAVE_GETPID")
      if [ "$cv_func_getpid" = yes ]; then echo "#define HAVE_GETPID 1"; else echo "/* #undef HAVE_GETPID */"; fi
      ;;
    "#undef HAVE_NO_SUCH_FUNCTION_XYZ")
      if [ "$cv_func_no_such_function_xyz" = yes ]; then echo "#define HAVE_NO_SUCH_FUNCTION_XYZ 1"; else echo "/* #undef HAVE_NO_SUCH_FUNCTION_XYZ */"; fi
      ;;
    "#undef SIZEOF_INT") echo "#define SIZEOF_INT $cv_sizeof_int" ;;
    *) printf '%s\n' "$line" ;;
  esac
done <"$here/config.h.in" >"$out/config.h.tmp"
mv "$out/config.h.tmp" "$out/config.h"
echo "wrote $out/config.h"
