#!/bin/sh
# exitcodes.sh MODE: the POSIX-side exit status rules that Nushell replaces.
#   pipe       status of `sh -c 'exit 3' | cat` without pipefail
#   pipefail   the same pipeline after `set -o pipefail`, or "unsupported" if the shell lacks it
#   signal     status of a foreground child killed by SIGTERM
#   continue   does the script go on after a failing command?
#   errexit    the same, after `set -e`
case $1 in
  pipe)
    /bin/sh -c 'exit 3' | cat >/dev/null
    echo "$?"
    ;;
  pipefail)
    # shellcheck disable=SC3040 # pipefail is in POSIX.1-2024; the probe keeps older shells working
    if (set -o pipefail) >/dev/null 2>&1; then
      # shellcheck disable=SC3040 # guarded by the probe above
      set -o pipefail
      /bin/sh -c 'exit 3' | cat >/dev/null
      echo "supported $?"
    else
      echo unsupported
    fi
    ;;
  signal)
    # shellcheck disable=SC2016 # $$ must reach the child shell unexpanded
    { /bin/sh -c 'kill -TERM $$'; } 2>/dev/null
    echo "$?"
    ;;
  continue)
    /bin/sh -c 'exit 3'
    echo after
    ;;
  errexit)
    set -e
    /bin/sh -c 'exit 3'
    echo after
    ;;
  *)
    echo "usage: exitcodes.sh pipe|pipefail|signal|continue|errexit" >&2
    exit 2
    ;;
esac
