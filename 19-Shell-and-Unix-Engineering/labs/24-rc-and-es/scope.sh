#!/bin/sh
# scope.sh: what a POSIX function saves and restores, and what it lets you replace.
# es has lexical let, dynamic local, and replaceable hooks; POSIX sh has positional
# parameters that are restored on return, one global variable namespace, and functions
# that may shadow regular built-ins but not special ones (XCU 2.9.1.4, 2.9.5).
# Usage: scope.sh MODE
#   leak        an assignment inside a function is visible after it returns
#   posparams   set -- inside a function does not outlive the call
#   override    a function named pwd wins over the built-in, and command pwd gets past it
mode=${1:?usage: scope.sh MODE}
case $mode in
  leak)
    x=outer
    f() {
      x=inner
    }
    f
    printf 'x=%s\n' "$x"
    ;;
  posparams)
    f() {
      set -- changed
      printf 'in=%s\n' "$*"
    }
    set -- orig1 orig2
    f a b
    printf 'after=%s\n' "$*"
    ;;
  override)
    pwd() {
      echo spoof
    }
    spoofed=$(pwd)
    real=$(command pwd)
    if [ -d "$real" ]; then
      printf 'function=%s bypass=directory\n' "$spoofed"
    else
      printf 'function=%s bypass=%s\n' "$spoofed" "$real"
    fi
    ;;
  *)
    echo "scope.sh: unknown mode: $mode" >&2
    exit 2
    ;;
esac
