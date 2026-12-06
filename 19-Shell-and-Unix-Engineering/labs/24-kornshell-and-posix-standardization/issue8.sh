#!/bin/sh
# issue8: probes for three KornShell-lineage features that POSIX.1-2024 (Issue 8) finally standardized.
# Usage: issue8.sh MODE
#   pipefail      set -o pipefail: prints "absent" or the four statuses  "<rightmost failure> <one failure> <negated> <off>"
#   fallthrough   the case terminator ;&: prints "absent" or the letters the fall-through ran
#   dollar-quote  $'...': prints "absent" or the length of $'a\tb' and the result of $'\x41\103'
#   nul-rule      a$'b\0c'd: prints what the word expanded to
# Every construct runs in a subshell from an eval string: a shell without the feature fails to parse it,
# and that must cost one answer, never the whole script.

# shellcheck disable=SC2016 # the code strings belong to the shell under test, not to this one
q="'"
mode=${1-}
case $mode in
  pipefail)
    if (eval 'set -o pipefail') >/dev/null 2>&1; then
      (eval 'set -o pipefail; (exit 3) | (exit 4) | true; a=$?; (exit 3) | true; b=$?; ! (exit 3) | true; c=$?; set +o pipefail; (exit 3) | true; d=$?; echo "$a $b $c $d"')
    else
      echo absent
    fi
    ;;
  fallthrough)
    code='case b in a) printf A ;& b) printf B ;& c) printf C ;; d) printf D ;; esac; echo'
    if out=$( (eval "$code") 2>/dev/null); then
      printf '%s\n' "$out"
    else
      echo absent
    fi
    ;;
  dollar-quote)
    code='x=$'$q'a\tb'$q'; y=$'$q'\x41\103'$q'; echo "${#x} $y"'
    (eval "$code") 2>/dev/null
    ;;
  nul-rule)
    # a null byte that survives expansion is shown as @
    code='printf "%s\n" a$'$q'b\0c'$q'd'
    # shellcheck disable=SC2312 # NUL bytes cannot be stored in a shell variable before tr
    (eval "$code") 2>/dev/null | tr '\000' '@'
    ;;
  *)
    echo "usage: issue8.sh pipefail|fallthrough|dollar-quote|nul-rule" >&2
    exit 2
    ;;
esac
