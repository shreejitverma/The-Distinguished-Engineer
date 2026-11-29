#!/bin/sh
# under.sh HELPER CODE: run CODE with the shell under test (LAB_SHELL, default sh) as the program
# that HELPER launches: HELPER SHELL -c CODE. The tests use it to make the shell under test the
# main process of a simulated service.
# LAB_SHELL may hold several words ("zsh --emulate sh"), so it goes through eval.
[ "$#" -eq 2 ] || {
  printf 'usage: %s HELPER CODE\n' "$0" >&2
  exit 2
}
eval "\"\$1\" ${LAB_SHELL:-sh} -c \"\$2\""
