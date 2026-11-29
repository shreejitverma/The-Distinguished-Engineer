#!/bin/sh
# ksh93-demo: a type, a compound variable, a nameref, a discipline, ${ list;} and a filescan loop.
# The ksh93 code sits in a quoted eval string so that a shell without these features, and every
# formatter and linter, can still read this file; it prints UNSUPPORTED and exits 3 outside ksh93.
# Usage: ksh93 ksh93-demo.sh FILE      FILE holds "name quantity unit-price" lines.

if ! command -v redirect >/dev/null 2>&1; then
  echo UNSUPPORTED
  exit 3
fi
# shellcheck disable=SC2034 # read by the ksh93 code in the eval string below
file=$1

eval '
  # A type: data members, a method, and a set discipline that clamps negative quantities.
  typeset -T Item_t=(
    typeset name
    integer qty=0
    float price=0
    function total { print -- $((_.qty * _.price)); }
    function qty.set { ((.sh.value < 0)) && .sh.value=0; }
  )

  # A nameref: the caller passes the NAME of the variable that receives the result.
  function sum_into {
    nameref out=$1
    typeset -i n
    for n in "${@:2}"; do ((out += n)); done
  }

  # ${ list;} runs in the current shell, so it can update state without a fork.
  count=0
  last=${
    count=$((count + 1))
    print -- "set from funsub"
  }

  Item_t it
  compound report=(integer lines=0 float value=0)
  typeset -A seen
  while <"$file"; do
    # In the loop body $REPLY is the line and $1 $2 $3 are its fields.
    it.name=$1 it.qty=$2 it.price=$3
    ((report.lines++))
    ((report.value += $(it.total)))
    seen[${it.name}]=${it.qty}
    print -- "${it.name} qty=${it.qty} total=$(it.total)"
  done
  sum_into grand 1 2 3
  print -- "lines=${report.lines} value=${report.value} grand=$grand"
  print -- "distinct=${#seen[@]}"
  print -- "funsub: count=$count last=$last"
'
