#!/bin/sh
# bashism-probe: evaluate ONE named feature in the shell that runs this script and print what it computed.
# Usage: bashism-probe.sh FEATURE DIR
#   FEATURE  one of the names in the case statement below
#   DIR      an existing scratch directory the probe may write into (it never removes anything)
# Output: the snippet's own output, with stderr discarded.
# A shell that rejects the syntax prints nothing and exits non-zero; a shell that silently does
# something else prints that other result, which is the dangerous case the note is about.
# Each snippet runs through eval, so a parse error is confined to the one feature being probed.
exec 2>/dev/null
feature=${1:?feature name required}
# shellcheck disable=SC2034 # d is read by the evaluated snippets
d=${2:?scratch directory required}
# An empty working directory keeps unquoted patterns such as a* literal for a shell that globs them.
cd "$d" || exit 2
# shellcheck disable=SC2016 # each snippet is code for the shell under test, not for this script
case $feature in
  dbracket) snippet='[[ abc == a* ]] && echo result=match' ;;
  subst) snippet='x=banana; echo "result=${x/an/AN}"' ;;
  substr) snippet='x=banana; echo "result=${x:1:3}"' ;;
  upper) snippet='x=banana; echo "result=${x^^}"' ;;
  array) snippet='a=(x y z); echo "result=${a[1]}"' ;;
  dollar-sq) snippet="x=\$'a\\tb'; echo \"result=\${#x}\"" ;;
  brace) snippet='echo "result=$(echo {a,b})"' ;;
  procsub) snippet='x=$(cat <(echo hi)); echo "result=$x"' ;;
  herestring) snippet='x=$(cat <<< hi); echo "result=$x"' ;;
  amp-redir) snippet='{ echo out; } &> "$d/amp"; wait; echo "result=$(cat "$d/amp")"' ;;
  source) snippet='printf "v=1\n" > "$d/src"; source "$d/src"; echo "result=$v"' ;;
  function-kw) snippet='function fn { echo result=fn; }; fn' ;;
  pipefail) snippet='set -o pipefail; false | true; echo "result=$?"' ;;
  echo-e) snippet='x=$(echo -e "a\tb"); echo "result=${#x}"' ;;
  arith-incr) snippet='i=1; echo "result=$((i++)) $i"' ;;
  arith-pow) snippet='echo "result=$((2**3))"' ;;
  test-eqeq) snippet='[ a == a ] && echo result=eq' ;;
  random) snippet='echo "result=${RANDOM+set}"' ;;
  pipestatus) snippet='false | true; echo "result=${PIPESTATUS+set}"' ;;
  indirect) snippet='n=v; v=val; echo "result=${!n}"' ;;
  fd10) snippet='x=$(echo hi 10>&1); echo "result=$x"' ;;
  type-t) snippet='echo "result=$(type -t cd)"' ;;
  let) snippet='let x=1+2; echo "result=$x"' ;;
  local-list) snippet='fn() { local a=1 b=2; echo "$a$b"; }; fn; echo "result=${b-unset}"' ;;
  nt-missing) snippet='if [ "$d" -nt "$d/no-such-file" ]; then echo result=true; else echo result=false; fi' ;;
  caret) snippet='case a in [^b]) echo result=negates ;; *) echo result=literal ;; esac' ;;
  printf-q) snippet='echo "result=$(printf %q "a b")"' ;;
  *)
    echo "unknown feature: $feature"
    exit 64
    ;;
esac
eval "$snippet"
