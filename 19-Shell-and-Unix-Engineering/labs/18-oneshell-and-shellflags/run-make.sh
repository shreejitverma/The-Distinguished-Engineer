#!/bin/sh
# run-make.sh: run GNU make (3.82 or later, with the oneshell feature) on a makefile from the lab.
# Usage: run-make.sh MAKEFILE [MAKE-ARG...]
#        run-make.sh --version     print the chosen make's version banner
# LABDIR (this directory) is passed to make on the command line; the makefiles use it to name
# the SHELL wrappers.  Exit status 99 means no suitable make exists, which must fail the test.
case $0 in
  */*) dir=${0%/*} ;;
  *) dir=. ;;
esac
here=$(cd "$dir" && pwd)
unset MAKEFLAGS MFLAGS MAKELEVEL MAKEOVERRIDES GNUMAKEFLAGS MAKEFILES
found=
for candidate in gmake make; do
  if command -v "$candidate" >/dev/null 2>&1; then
    # shellcheck disable=SC2016 # the dollar signs belong to make
    features=$(printf 'x:\n\t@echo "[$(filter oneshell,$(.FEATURES))]"\n' | "$candidate" -f - x 2>/dev/null)
    if [ "$features" = "[oneshell]" ]; then
      found=$candidate
      break
    fi
  fi
done
if [ -z "$found" ]; then
  echo "run-make.sh: no GNU make with the oneshell feature (3.82 or later) on PATH" >&2
  exit 99
fi
if [ "$1" = --version ]; then
  exec "$found" --version
fi
mk=$1
shift
exec "$found" -f "$mk" LABDIR="$here" "$@"
