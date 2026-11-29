#!/bin/sh
# bash-p-probe.sh: what `#!/bin/bash -pu` (the shebang of bin/brew) changes about bash startup.
#
# Usage: bash-p-probe.sh MODE WORKDIR
#   benv-plain    BASH_ENV names a file: a plain bash sources it before the command
#   benv-p        the same under bash -p: BASH_ENV is ignored
#   func-plain    a function exported from the parent shell (`export -f`) is visible in a plain bash
#   func-p        under bash -p the imported function is not visible
#   shebang       a script whose first line is `#!BASH -pu` runs with both p and u in $-
# bash is found with `command -v bash`; set LAB_BASH to pick another one.
# WORKDIR must exist; the script writes only inside it and never removes anything.
set -u

mode=${1-}
work=${2-}
{ [ -n "$mode" ] && [ -d "$work" ]; } || {
  echo "usage: bash-p-probe.sh MODE WORKDIR" >&2
  exit 2
}
bash_bin=${LAB_BASH:-$(command -v bash)} || {
  echo "bash-p-probe.sh: no bash on PATH" >&2
  exit 2
}

echo 'echo BASH_ENV-ran' >"$work/benv"

case $mode in
  benv-plain)
    BASH_ENV="$work/benv" "$bash_bin" -c 'echo body'
    ;;
  benv-p)
    BASH_ENV="$work/benv" "$bash_bin" -p -c 'echo body'
    ;;
  func-plain | func-p)
    flag=
    [ "$mode" = func-p ] && flag=-p
    # shellcheck disable=SC2016,SC2086 # $0 is the outer bash's operand; $flag is empty or one word
    out=$("$bash_bin" -c 'f() { echo imported; }; export -f f; exec "$0" '"$flag"' -c f' "$bash_bin" 2>&1)
    if [ "$out" = imported ]; then echo "function imported"; else echo "function not imported"; fi
    ;;
  shebang)
    # The case statements belong to the generated script.
    printf '#!%s -pu\ncase $- in *p*) echo p=yes ;; *) echo p=no ;; esac\ncase $- in *u*) echo u=yes ;; *) echo u=no ;; esac\n' \
      "$bash_bin" >"$work/sb"
    chmod +x "$work/sb"
    "$work/sb"
    ;;
  *)
    echo "bash-p-probe.sh: unknown mode: $mode" >&2
    exit 2
    ;;
esac
