#!/bin/sh
# shellcheck shell=ksh
# mksh-probe: print observable behavior per mode, for the mksh note.
# Every probe computes what it reports; constructs one shell rejects at parse time live in eval strings.
# Usage: mksh-probe.sh arith|unsigned|subst|regex|assoc|brace|posixmode|fscope|utf8
#        mksh-probe.sh rename SCRATCH_DIR
#        mksh-probe.sh ifs|envint SHELL [SHELL_ARG...]
#        mksh-probe.sh lastexec|arithsub SCRATCH_DIR SHELL [SHELL_ARG...]
mode=${1-}
[ "$#" -gt 0 ] && shift
case $mode in
  arith)
    # 32-bit wraparound in mksh; the host's long (64-bit here) elsewhere.
    printf '%s %s\n' "$((2147483647 + 1))" "$((1 << 32))"
    ;;
  unsigned)
    # A leading '#' makes the whole expression unsigned; '^>' rotates right.
    (eval 'printf "%s %s\n" "$(( #-1 ))" "$(( #1 ^> 1 ))"') 2>&1
    ;;
  ifs)
    # POSIX.1-2024 XCU 2.5.3: the shell sets IFS to <space><tab><newline> when it is invoked.
    # shellcheck disable=SC2016 # the code belongs to the child shell
    IFS=: "$@" -c 'x=a:b; set -- $x; echo "$#"'
    ;;
  envint)
    # foo and bar arrive from the environment; mksh refuses to coerce an imported string to an
    # integer unless the value is re-assigned explicitly.
    # shellcheck disable=SC2016 # the code belongs to the child shell
    foo=1+1 bar=1+1 "$@" -c 'typeset -i foo 2>/dev/null; typeset -i bar=$bar 2>/dev/null; printf "[%s] [%s]\n" "$foo" "$bar"'
    ;;
  arithsub)
    # Arithmetic context evaluates an array subscript found in a variable's value, command
    # substitution included, even when the variable came from the environment.
    scratch=$1
    shift
    # shellcheck disable=SC2016 # the code belongs to the child shell
    x="a[\$(: >$scratch/ran)]" "$@" -c 'echo $((x))' >/dev/null 2>&1
    if [ -e "$scratch/ran" ]; then echo executed; else echo inert; fi
    ;;
  subst)
    # Function substitution ${ list; } and value substitution ${| list; }.
    f=$(eval 'echo "${ echo inner; }"' 2>/dev/null) || f=ERR
    v=$(eval 'echo "${| REPLY=v; }"' 2>/dev/null) || v=ERR
    printf 'F=%s V=%s\n' "$f" "$v"
    ;;
  regex)
    # mksh has no =~; the parser rejects it and the (sub)shell exits.
    (eval '[[ abc =~ b ]]') 2>&1
    echo "rc=$?"
    ;;
  assoc)
    # mksh has no associative arrays: typeset -A is an unknown option.
    (eval 'typeset -A h') 2>&1
    echo "rc=$?"
    ;;
  brace)
    # Alternation yes, numeric ranges no.
    echo {a,b}c {1..3}
    ;;
  posixmode)
    # Default mode, then set -o posix: octal constants, echo escapes, braces.
    oct=$((010 + 1))
    # shellcheck disable=SC2028,SC2116 # echo's handling of a backslash escape is the behavior under test
    e=$(echo 'a\tb')
    b=$(echo {a,b})
    echo "oct=$oct echo=${#e} brace=$b"
    eval 'set -o posix' 2>&1
    oct=$((010 + 1))
    # shellcheck disable=SC2028,SC2116 # echo's handling of a backslash escape is the behavior under test
    e=$(echo 'a\tb')
    b=$(echo {a,b})
    echo "oct=$oct echo=${#e} brace=$b"
    ;;
  fscope)
    # unset of a function-local variable: does the outer variable show through?
    x=outer
    f() {
      typeset x=inner
      unset x
      echo "[${x-unset}]"
    }
    f
    ;;
  utf8)
    # Non-interactive mksh counts octets until set -U; set +U goes back.
    export LC_ALL=C.UTF-8
    x=$(printf '\303\244')
    a=${#x}
    (eval 'set -U') >/dev/null 2>&1 || exit 3
    eval 'set -U'
    b=${#x}
    eval 'set +U'
    c=${#x}
    echo "$a $b $c"
    ;;
  rename)
    # rename is a builtin around rename(2) that defers to an external rename unless called through builtin.
    dir=$1
    : >"$dir/a"
    echo kept >"$dir/b"
    builtin rename "$dir/b" "$dir/a" 2>&1
    echo "rc=$?"
    if [ -e "$dir/b" ]; then echo b-exists; else echo b-gone; fi
    /bin/cat "$dir/a"
    ;;
  lastexec)
    # Does 'SHELL -c CMD' replace itself with the command? Compare $! (the shell's pid)
    # with the pid the child script reports.
    scratch=$1
    shift
    printf 'echo $$ >%s/pid\n' "$scratch" >"$scratch/child.sh"
    report() {
      "$@" &
      outer=$!
      wait "$outer"
      read -r inner <"$scratch/pid"
      if [ "$outer" = "$inner" ]; then echo exec; else echo fork; fi
    }
    unq=$(report "$@" -c "/bin/sh $scratch/child.sh")
    quo=$(report "$@" -c "/bin/sh \"$scratch/child.sh\"")
    lst=$(report "$@" -c ":; /bin/sh $scratch/child.sh")
    echo "unquoted=$unq quoted=$quo list=$lst"
    ;;
  *)
    echo "usage: mksh-probe.sh MODE" >&2
    exit 2
    ;;
esac
