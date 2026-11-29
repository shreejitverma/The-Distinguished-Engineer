#!/bin/sh
# Drill 4: export V=$(cmd) reports the status of export, not of cmd.
# Usage: d04-masked-status.sh broken|fixed
# Prints the status the script can see after assigning from a failing command.
mode=${1-}

broken() {
  # shellcheck disable=SC2046,SC2155 # the bug under study: export masks the command substitution status
  export V=$(false)
  echo "$?"
}

fixed() {
  V=$(false)
  st=$?
  export V
  echo "$st"
}

case $mode in
  broken) broken ;;
  fixed) fixed ;;
  *)
    echo "usage: $0 broken|fixed" >&2
    exit 2
    ;;
esac
