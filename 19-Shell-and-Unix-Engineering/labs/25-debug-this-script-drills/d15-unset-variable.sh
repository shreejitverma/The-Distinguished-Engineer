#!/bin/sh
# Drill 15: a misspelled variable name expands to nothing and turns a path into "/obj".
# Usage: d15-unset-variable.sh broken|guarded
# Prints the directory a cleanup step would remove (it removes nothing).
mode=${1-}
BUILD_DIR=/work/build
export BUILD_DIR
unset BUILD_DR

broken() {
  # shellcheck disable=SC2153,SC2154 # the bug under study: BUILD_DR is a typo for BUILD_DIR
  printf 'would remove %s/obj\n' "$BUILD_DR"
}

guarded() {
  # shellcheck disable=SC2154 # still the typo, but now it is fatal
  printf 'would remove %s/obj\n' "${BUILD_DR:?BUILD_DR is not set}"
}

case $mode in
  broken) broken ;;
  guarded) guarded ;;
  *)
    echo "usage: $0 broken|guarded" >&2
    exit 2
    ;;
esac
