#!/bin/sh
# gates.sh: the executable exit criteria of the Shell Mastery Study Plan.
# Each gate prints what the shell running it observed; the learner predicts the line first.
#
# Usage: gates.sh GATE
#   pid-identity      Gate A: $$ in a subshell and in a child shell
#   signal-status     Gate A: the status of a child killed by SIGTERM
#   unquoted-at       Gate B: field splitting of an unquoted $@
#   redirect-order    Gate B: 2>&1 before and after >/dev/null
#   cmdsub-newlines   Gate B: trailing newlines of a command substitution
#   assign-status     Gate B: $? after an assignment whose value is a command substitution
#   errexit-exceptions  Gate C: where set -e does not fire
#   pipeline-status   Gate C: $? of a pipeline, with and without pipefail
#   exit-trap         Gate C: the EXIT trap and the exit status

set -u

count() {
  printf '%s\n' "$#"
}

case ${1:-} in
  pid-identity)
    parent=$$
    sub=$(printf '%s\n' "$$")
    # shellcheck disable=SC2016 # the child shell must expand $$ itself
    child=$(/bin/sh -c 'echo $$')
    if [ "$parent" = "$sub" ]; then a=same; else a=different; fi
    if [ "$parent" = "$child" ]; then b=same; else b=different; fi
    printf 'subshell-pid=%s child-pid=%s\n' "$a" "$b"
    ;;
  signal-status)
    # The braces carry the redirection that hides a "Terminated" job notice some shells print.
    # shellcheck disable=SC2016 # the child shell must expand $$ itself
    { /bin/sh -c 'kill -TERM $$'; } 2>/dev/null
    killed=$?
    /bin/sh -c 'exit 143'
    plain=$?
    printf 'killed=%s exit=%s\n' "$killed" "$plain"
    ;;
  unquoted-at)
    set -- 'a b' c
    q=$(count "$@")
    # shellcheck disable=SC2068,SC2086,SC2248 # the gate measures unquoted splitting on purpose
    u=$(count $@)
    printf 'quoted=%s unquoted=%s\n' "$q" "$u"
    ;;
  redirect-order)
    both() {
      echo out
      echo err >&2
    }
    a=$(both 2>&1 >/dev/null)
    # shellcheck disable=SC2327,SC2328 # the empty result is the point: stdout went to /dev/null first
    b=$(both >/dev/null 2>&1)
    printf 'dup-then-null=[%s] null-then-dup=[%s]\n' "$a" "$b"
    ;;
  cmdsub-newlines)
    x=$(printf 'a\n\n\n')
    printf 'length=%s\n' "${#x}"
    ;;
  assign-status)
    # shellcheck disable=SC2034 # only the status of the assignment matters
    x=$(exit 5)
    printf 'status=%s\n' "$?"
    ;;
  errexit-exceptions)
    f() {
      false
      echo in-function
    }
    set -e
    # shellcheck disable=SC2310 # calling f in an if condition is the exception being shown
    if f; then :; fi
    false && true
    echo after-and-list
    (
      false
      echo one
    ) | cat
    echo two
    ;;
  pipeline-status)
    false | true
    first=$?
    true | false
    last=$?
    # shellcheck disable=SC3040 # pipefail is feature-detected before it is used
    if (set -o pipefail) 2>/dev/null; then
      set -o pipefail
      false | true
      pf=$?
    else
      pf=unsupported
    fi
    printf 'false-true=%s true-false=%s pipefail-false-true=%s\n' "$first" "$last" "$pf"
    ;;
  exit-trap)
    trap 'echo cleanup' EXIT
    exit 3
    ;;
  *)
    sed -n '2,15p' "$0" >&2
    exit 2
    ;;
esac
