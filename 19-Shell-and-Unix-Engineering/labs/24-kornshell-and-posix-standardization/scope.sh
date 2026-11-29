#!/bin/sh
# scope: what a function call may change in its caller, for the two ksh function forms.
# Usage: scope.sh STYLE ASPECT
#   STYLE   posix    name() { ...; }           the form POSIX.2 standardized
#           keyword  function name { ...; }    the KornShell form
#   ASPECT  var      does `typeset x=6` inside the function change the caller's x? prints x afterwards
#           opt      does `set -f` inside the function stay in effect? prints leaked or restored
# Prints a single word, or "unsupported" when the shell lacks the syntax (or typeset).
# The probe runs in a subshell and in an eval string, so a syntax error cannot kill the caller.

# shellcheck disable=SC2016 # the code strings belong to the shell under test, not to this one
style=${1-}
aspect=${2-}
case $style in
  posix) def='f() { BODY; }' ;;
  keyword) def='function f { BODY; }' ;;
  *)
    echo "usage: scope.sh posix|keyword var|opt" >&2
    exit 2
    ;;
esac
case $aspect in
  var)
    body='typeset x=6'
    prog='command -v typeset >/dev/null 2>&1 || exit 3; x=5; DEF; f; echo "$x"'
    ;;
  opt)
    body='set -f'
    prog='set +f; DEF; f; case $- in *f*) echo leaked ;; *) echo restored ;; esac'
    ;;
  *)
    echo "usage: scope.sh posix|keyword var|opt" >&2
    exit 2
    ;;
esac
def=${def%%BODY*}$body${def#*BODY}
prog=${prog%%DEF*}$def${prog#*DEF}
if out=$( (eval "$prog") 2>/dev/null); then
  printf '%s\n' "$out"
else
  echo unsupported
fi
