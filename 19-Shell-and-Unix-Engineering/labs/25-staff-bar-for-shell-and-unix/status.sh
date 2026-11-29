#!/bin/sh
# status.sh MODE: show where a failure is lost on the way to the caller.
# Modes: pipeline, pipefail, errexit-function, errexit-subshell, errexit-andlist, mask.
# Usage: status.sh MODE
case ${1-} in
  pipeline)
    # POSIX.1-2024 XCU 2.9.2: without pipefail the status is the last command's.
    false | true
    echo "pipeline:$?"
    ;;
  pipefail)
    # (set -o pipefail) in a subshell detects support without ending this shell.
    # shellcheck disable=SC3040 # pipefail is feature-detected on the next line
    if (set -o pipefail) 2>/dev/null; then
      # shellcheck disable=SC3040 # guarded by the detection above
      set -o pipefail
      false | true
      echo "pipefail:$?"
    else
      echo "pipefail:unsupported"
    fi
    ;;
  errexit-function)
    # POSIX.1-2024 XCU set, APPLICATION USAGE: -e is ignored in a function called from an if.
    set -e
    f() {
      false
      echo reached
    }
    # shellcheck disable=SC2310 # calling f from an if is the point of this probe
    if f; then echo "f:ok"; fi
    ;;
  errexit-subshell)
    # POSIX.1-2024 XCU set -e example: the subshell dies, the pipeline status is 0, echo two runs.
    set -e
    (
      false
      echo one
    ) | cat
    echo two
    ;;
  errexit-andlist)
    # A failed AND-OR list at top level is exempt, but the same list ending a function is not.
    set -e
    false && echo never
    echo continued
    g() { false && echo never; }
    g
    echo survived
    ;;
  mask)
    # shellcheck disable=SC2034 # v is assigned only to show that the assignment keeps the status
    v=$(false)
    echo "plain:$?"
    # shellcheck disable=SC2155 # the masked status is the point of this probe
    export w="$(false)"
    echo "export:$?"
    ;;
  *)
    echo "usage: status.sh pipeline|pipefail|errexit-function|errexit-subshell|errexit-andlist|mask" >&2
    exit 2
    ;;
esac
