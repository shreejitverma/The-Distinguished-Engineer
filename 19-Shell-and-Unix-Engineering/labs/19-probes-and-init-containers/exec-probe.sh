#!/bin/sh
# exec-probe: run ARGV the way a kubelet exec probe does and classify the result by exit status.
# The command is exec'd as an argument vector, never parsed by a shell (the ExecAction.Command comment
# in k8s.io/api core/v1/types.go says so); a shell appears only when the argv names one.
# Usage: exec-probe.sh CMD [ARG...]
if [ "$#" -eq 0 ]; then
  echo "usage: exec-probe.sh CMD [ARG...]" >&2
  exit 2
fi
"$@"
rc=$?
if [ "$rc" -eq 0 ]; then
  echo "success"
else
  echo "failure status=$rc"
fi
