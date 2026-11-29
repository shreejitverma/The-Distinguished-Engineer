#!/bin/sh
# ksh93-probe: one probe per ksh93 feature, safe to run under any shell.
# Every ksh93-only snippet lives in a single-quoted string passed to eval, so a shell that cannot
# parse it (mksh reads a whole file before running it) still starts, and reports UNSUPPORTED.
# Usage: ksh93-probe.sh MODE [SCRATCHDIR]
#   gate        print which ksh93-only and ksh-family commands exist, as name=yes|no lines
#   compound    compound variable with a typed member and a member added later
#   type        typeset -T type with a discipline function and a method
#   nameref     a nameref reaches a caller's local variable
#   scope       function-keyword functions are statically scoped, name() functions are not
#   discipline  get, set, and unset disciplines on one variable
#   filescan    while <file loop: REPLY holds the line and the fields land in $1, $2, ...
#   subshell    virtual subshell: side effects stay inside, and an external child shows whether it forked
#   arith       base#n constants, **, floating point, and a leading-zero literal next to a leading-zero variable
#   funsub      ${ list;} runs in the current shell, $( list ) does not
#   injection   command substitution inside an arithmetic subscript read from a variable
#   posix       what set -o posix turns on and off
#   status      exit status of a child killed by SIGTERM
# Exit status: 0 when the probe ran, 3 when the shell lacks the ksh93 feature (prints UNSUPPORTED).

mode=${1:-gate}
scratch=${2:-.}

# need_ksh93: ksh93-only probes stop here in every other shell.
need_ksh93() {
  if ! command -v redirect >/dev/null 2>&1; then
    echo UNSUPPORTED
    exit 3
  fi
}

case $mode in
  gate)
    for name in compound enum redirect print; do
      if command -v "$name" >/dev/null 2>&1; then
        printf '%s=yes\n' "$name"
      else
        printf '%s=no\n' "$name"
      fi
    done
    ;;
  compound)
    need_ksh93
    eval '
    compound c=(x=1 y=2 typeset -i n=3)
    c.z=9
    print "${c.x} ${c.y} ${c.n} ${c.z}"
    compound d=c
    d.x=changed
    print "${c.x} ${d.x} ${d.y}"
  '
    ;;
  type)
    need_ksh93
    eval '
    typeset -T Counter_t=(
      integer n=0
      function inc { (( _.n++ )); }
    )
    Counter_t a b
    a.inc; a.inc; b.inc
    print "${a.n} ${b.n}"
  '
    ;;
  nameref)
    need_ksh93
    eval '
    function setit { nameref r=$1; r=changed; }
    function outer { typeset v=orig; setit v; print "$v"; }
    v=global
    outer
    print "$v"
  '
    ;;
  scope)
    need_ksh93
    eval '
    v=global
    function a { typeset v=a_local; b; c; }
    function b { print "b:$v"; }
    c() { print "c:$v"; }
    a
  '
    ;;
  discipline)
    need_ksh93
    eval '
    x=1
    function x.get { .sh.value=$(( x * 10 )); }
    function x.set { print "set ${.sh.name}=${.sh.value}"; }
    function x.unset { print "unset ${.sh.name}"; }
    x=5
    print "read $x"
    unset x
  '
    ;;
  filescan)
    need_ksh93
    file=$scratch/lines.txt
    printf 'one two three\nfour five\n' >"$file"
    eval '
    while <"$file"; do print "[$REPLY] [$1] [$2] [$#]"; done
  '
    ;;
  subshell)
    need_ksh93
    eval '
    x=1
    ( x=2; cd / )
    print "x=$x"
    # an external child reports the PID of its parent: the main shell for a virtual subshell, the subshell itself once forked
    ( p=$(/bin/sh -c "echo \$PPID"); if [ "$p" = "$$" ]; then print "virtual=same"; else print "virtual=differ"; fi )
    ( p=$(/bin/sh -c "echo \$PPID"); if [ "$p" = "$$" ]; then print "async=same"; else print "async=differ"; fi ) &
    wait
  '
    ;;
  arith)
    need_ksh93
    eval '
    m=010
    print $(( 2**10 )) $(( 16#ff )) $(( 36#zz )) $(( 7/2 )) $(( 7/2.0 ))
    print "var=$(( m + 1 )) literal=$(( 010 + 1 ))"
  '
    ;;
  funsub)
    x=1
    if (eval 'y=${ x=2; echo hi;}') 2>/dev/null; then
      eval 'y=${ x=2; echo hi;}'
      printf 'funsub x=%s y=%s\n' "$x" "$y"
    else
      echo UNSUPPORTED
    fi
    x=1
    # shellcheck disable=SC2030 # the assignment inside $( ) is lost on purpose
    y=$(
      x=2
      echo hi
    )
    # shellcheck disable=SC2031 # reading x after the subshell shows the lost assignment
    printf 'comsub x=%s y=%s\n' "$x" "$y"
    ;;
  injection)
    cd "$scratch" || exit 2
    rm -f marker
    if ! (eval 'a=(1 2 3)') 2>/dev/null; then
      echo NOARRAY
      exit 0
    fi
    # shellcheck disable=SC2016 # the expansion belongs to the shell under test
    (eval 'a=(1 2 3); i="a[\$(: >marker)]"; : $(( i ))') 2>/dev/null
    if [ -e marker ]; then echo executed; else echo blocked; fi
    ;;
  posix)
    need_ksh93
    eval '
    echo {a,b}
    set -o posix
    echo {a,b}
    [ -o braceexpand ] && print "braceexpand=on" || print "braceexpand=off"
    [ -o letoctal ] && print "letoctal=on" || print "letoctal=off"
  '
    ;;
  status)
    need_ksh93
    /bin/sleep 5 &
    pid=$!
    kill -TERM "$pid"
    { wait "$pid"; } 2>/dev/null
    echo "$?"
    ;;
  *)
    echo "usage: $0 gate|compound|type|nameref|scope|discipline|filescan|subshell|arith|funsub|injection|posix|status [SCRATCHDIR]" >&2
    exit 64
    ;;
esac
