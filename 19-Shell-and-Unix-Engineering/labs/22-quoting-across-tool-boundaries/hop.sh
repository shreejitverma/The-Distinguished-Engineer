#!/bin/sh
# hop.sh: cross one string-reparsing boundary, the way ssh and sh -c do.
# The receiving shell is a fresh "$LAB_SHELL" (default sh), so its quote rules are the ones under test.
# Usage: hop.sh joined ARG...        join ARG... with single spaces (ssh.c does this), run the string with -c
#        hop.sh quoted ARG...        single-quote every ARG first, then join and run with -c
#        hop.sh script SCRIPT ARG... send SCRIPT on stdin to "sh -s -- ARG..."; ARG... cross as argv, unquoted
# Example: hop.sh joined showargs.sh 'a b'  ->  2 args: <a> <b>
# shellcheck source=SCRIPTDIR/quote_lib.sh
. "${0%/*}/quote_lib.sh"
mode=${1?mode}
shift
case $mode in
  joined)
    cmd=
    sep=
    for arg in "$@"; do
      cmd=$cmd$sep$arg
      sep=' '
    done
    ;;
  quoted)
    cmd=$(sh_quote_words "$@")
    ;;
  script)
    script=${1?script}
    shift
    # LAB_SHELL is a command plus words ("busybox ash"), so it goes through eval; "$@" stays the data.
    printf '%s\n' "$script" | eval "${LAB_SHELL:-sh} -s -- \"\$@\""
    exit
    ;;
  *)
    printf 'hop.sh: unknown mode %s\n' "$mode" >&2
    exit 2
    ;;
esac
eval "${LAB_SHELL:-sh} -c \"\$cmd\""
