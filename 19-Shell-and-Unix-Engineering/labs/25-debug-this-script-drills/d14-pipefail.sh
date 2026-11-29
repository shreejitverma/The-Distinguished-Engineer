#!/bin/sh
# Drill 14: a failing producer hidden by the exit status of the last pipeline stage.
# Usage: d14-pipefail.sh broken|fixed
# Prints the pipeline status and whether pipefail could be enabled.
mode=${1-}

broken() {
  false | cat
  echo "status=$?"
}

fixed() {
  pf=no
  # shellcheck disable=SC3040 # pipefail is probed first, then used only where it exists
  if (set -o pipefail) 2>/dev/null; then
    set -o pipefail
    pf=yes
  fi
  false | cat
  echo "status=$? pipefail=$pf"
}

case $mode in
  broken) broken ;;
  fixed) fixed ;;
  *)
    echo "usage: $0 broken|fixed" >&2
    exit 2
    ;;
esac
