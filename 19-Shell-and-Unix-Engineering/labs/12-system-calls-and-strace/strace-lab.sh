#!/bin/sh
# strace-lab.sh OUTFILE STRACE_ARG...: run `strace -o OUTFILE STRACE_ARG...`.
# Exit 127 with a message when strace is not installed; otherwise exit with strace's own status,
# which is the traced command's status (strace(1) DIAGNOSTICS).
if [ "$#" -lt 2 ]; then
  echo "usage: strace-lab.sh OUTFILE STRACE_ARG..." >&2
  exit 64
fi
out=$1
shift
if ! command -v strace >/dev/null 2>&1; then
  echo "strace-lab: strace is not installed" >&2
  exit 127
fi
exec strace -o "$out" "$@"
