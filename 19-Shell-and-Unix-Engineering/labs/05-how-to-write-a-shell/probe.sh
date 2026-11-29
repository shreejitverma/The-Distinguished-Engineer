#!/bin/sh
# probe.sh MODE: print one measured fact about the shell that runs this script.
#   sigstatus  the $? this shell reports for a child that kills itself with SIGKILL
#   lastpipe   x if the last stage of a pipeline ran in the current shell, unset if it ran in a subshell
case ${1-} in
  sigstatus)
    # A group redirect hides the "Killed" job notice some shells print on their own stderr.
    { /bin/sh -c 'kill -KILL $$'; } 2>/dev/null
    printf '%s\n' "$?"
    ;;
  lastpipe)
    unset v
    # shellcheck disable=SC2030,SC2031 # the point is whether this assignment survives the pipeline
    printf 'x\n' | read -r v
    # shellcheck disable=SC2031 # reads the variable the pipeline stage may or may not have set
    printf '%s\n' "${v-unset}"
    ;;
  *)
    echo "usage: probe.sh sigstatus|lastpipe" >&2
    exit 2
    ;;
esac
