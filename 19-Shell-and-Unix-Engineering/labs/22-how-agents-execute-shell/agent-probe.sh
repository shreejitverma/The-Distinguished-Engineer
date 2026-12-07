#!/bin/sh
# agent-probe.sh: small probes run by the lab through the harness.
# Usage: agent-probe.sh tty        report which of fds 0, 1, 2 are terminals
#        agent-probe.sh cwd-env    report the physical working directory and AGENT_X
case ${1-} in
  tty)
    # Test the descriptors here, not inside $( ): a command substitution replaces fd 1 with a pipe.
    if [ -t 0 ]; then in=yes; else in=no; fi
    if [ -t 1 ]; then out=yes; else out=no; fi
    if [ -t 2 ]; then err=yes; else err=no; fi
    printf 'stdin=%s stdout=%s stderr=%s\n' "$in" "$out" "$err"
    ;;
  cwd-env)
    here=$(pwd -P) || exit 1
    printf 'cwd=%s AGENT_X=%s\n' "$here" "${AGENT_X-unset}"
    ;;
  *)
    echo "usage: agent-probe.sh tty|cwd-env" >&2
    exit 2
    ;;
esac
