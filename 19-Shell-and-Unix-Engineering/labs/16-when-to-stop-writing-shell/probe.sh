#!/bin/sh
# probe.sh MODE: print what this shell does at one structural limit that no amount of tuning removes.
# Each mode computes its answer from the shell under test; nothing printed here is a constant.
#
#   nul        bytes kept by a variable versus a pipe for the 3-byte payload a NUL b
#   trailing   bytes kept by command substitution versus a pipe for a payload ending in newlines
#   add32      2147483647 + 1 in arithmetic expansion
#   add64      9223372036854775807 + 1 in arithmetic expansion
#   float      3 / 2.0 in arithmetic expansion
#   errexit    which commands still run after a failure under set -e
#   csv        IFS=, read on a CSV line whose second field is quoted and holds a comma
#   array      whether a=(1 2 3) is accepted
#   rootglob   how many names "$X/"* expands to when X is empty
#   rootglob-guarded   the same expansion written "${X:?}/"*

mode=${1:?usage: probe.sh MODE}

case $mode in
  nul)
    { x=$(printf 'a\0b'); } 2>/dev/null
    pipe=$(printf 'a\0b' | wc -c)
    pipe=${pipe#"${pipe%%[! ]*}"} # BSD wc pads the count with blanks
    echo "var=${#x} pipe=$pipe"
    ;;
  trailing)
    x=$(printf 'a\n\n\n')
    pipe=$(printf 'a\n\n\n' | wc -c)
    pipe=${pipe#"${pipe%%[! ]*}"}
    echo "var=${#x} pipe=$pipe"
    ;;
  add32)
    echo "$((2147483647 + 1))"
    ;;
  add64)
    echo "$((9223372036854775807 + 1))"
    ;;
  float)
    # eval keeps the decimal point out of the parser of the shell that reads this file
    eval 'echo "$((3 / 2.0))"'
    ;;
  errexit)
    set -e
    f() {
      false
      echo in-if-continued
    }
    # shellcheck disable=SC2310 # the point of this mode: set -e is off inside an if condition
    if f; then echo if-true; fi
    false && true
    echo and-or-continued
    # shellcheck disable=SC2312 # the masked status of false is what this line demonstrates
    false | cat
    echo pipe-continued
    (
      false
      echo subshell-continued
    )
    echo after-subshell
    ;;
  csv)
    line='1,"x,y",3'
    IFS=, read -r a b c <<EOF
$line
EOF
    echo "a=<$a> b=<$b> c=<$c>"
    ;;
  array)
    eval 'a=(1 2 3)' && echo accepted
    ;;
  rootglob)
    X=
    set -- "$X/"*
    echo "$#"
    ;;
  rootglob-guarded)
    X=
    set -- "${X:?}/"*
    echo "reached $#"
    ;;
  *)
    echo "probe.sh: unknown mode: $mode" >&2
    exit 2
    ;;
esac
