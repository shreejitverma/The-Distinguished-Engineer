#!/bin/sh
# Drill 10: a failed cd does not stop a non-interactive shell, so the next command runs elsewhere.
# Usage: d10-cd-failure.sh broken|fixed DIR
# Removes the *.tmp files in DIR; the current directory is where a bug would strike.
mode=${1-}
dir=${2-}

broken() {
  # shellcheck disable=SC2164 # the bug under study: cd is not checked
  cd "$dir"
  rm -f ./*.tmp
}

fixed() {
  cd "$dir" || exit 1
  rm -f ./*.tmp
}

case $mode in
  broken) broken ;;
  fixed) fixed ;;
  *)
    echo "usage: $0 broken|fixed DIR" >&2
    exit 2
    ;;
esac
