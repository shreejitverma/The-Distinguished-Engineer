#!/bin/sh
# Probes for The Bash Parser: grammar facts that every POSIX shell must agree on.
# Usage: parser-probe.sh MODE [DIR]
#   assoc    - && and || have equal precedence and group to the left (POSIX.1-2024 XCU 2.9.3)
#   async    - in "a; b &" only the last and-or list is asynchronous (XCU 2.9.3.1)
#   fnredir  - a redirection after a function body belongs to the call, not the definition (XCU 2.9.5)
#   reserved - reserved words are recognized only in command position and only when unquoted (XCU 2.4)
# DIR (fnredir only) is a scratch directory the caller owns; the probe only writes DIR/out.
set -u

mode=${1:-}

case $mode in
  assoc)
    # Left grouping: (false && A) || B prints B; (true || C) && D prints D.
    # Right grouping would give false && (A || B) -> nothing, and true || (C && D) -> nothing.
    r1=$(false && echo A || echo B)
    r2=$(true || echo C && echo D)
    printf 'assoc=%s,%s\n' "$r1" "$r2"
    ;;
  async)
    # The assignment is the first and-or list: it must run in this shell, not in the background job.
    # If the whole list were asynchronous, x would still be unset when echo runs here and the line would read "x=".
    # The eval string keeps `a; b &` on one line, because shfmt rewrites separator layout outside a string.
    # shellcheck disable=SC2016 # $x must expand inside the eval text, after the assignment ran
    eval 'x=set; /bin/sleep 1 & echo "x=$x"'
    wait
    ;;
  fnredir)
    dir=${2:?scratch directory}
    out=$dir/out
    f() { echo hi; } >"$out"
    if [ -e "$out" ]; then def=present; else def=absent; fi
    f
    got=$(cat "$out")
    printf 'def=%s call=%s\n' "$def" "$got"
    ;;
  reserved)
    # Arguments are not in command position, so none of these words is reserved here.
    # shellcheck disable=SC1010 # bare reserved words as arguments are the behavior under test
    echo if then fi done
    # A quoted reserved word is an ordinary command name; it is not found (127).
    { "if"; } 2>/dev/null
    printf 'quoted-if=%s\n' "$?"
    # The word list of for is not a command position either.
    # shellcheck disable=SC1010 # the word list of for is not a command position
    for w in if then fi; do printf '%s,' "$w"; done
    echo
    ;;
  *)
    echo "usage: parser-probe.sh assoc|async|fnredir DIR|reserved" >&2
    exit 64
    ;;
esac
