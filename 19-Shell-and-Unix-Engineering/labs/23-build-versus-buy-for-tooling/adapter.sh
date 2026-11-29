#!/bin/sh
# adapter.sh: run a bought tool and translate its exit status into the organization's own contract.
# Organization contract: 0 clean, 10 findings, 20 tool error, 30 tool unavailable.
# The mapping assumes the ShellCheck convention (0 clean, 1 findings, 2-4 could not run properly).
# A tool that itself exits 126 or 127 is indistinguishable from a missing one; that is documented, not hidden.
# Usage: adapter.sh TOOL [ARG...]
# The tool's own output passes through; one summary line goes to stderr.
if [ "$#" -lt 1 ]; then
  echo "usage: adapter.sh TOOL [ARG...]" >&2
  exit 64
fi
"$@"
rc=$?
case $rc in
  0)
    class=clean
    out=0
    ;;
  1)
    class=findings
    out=10
    ;;
  126 | 127)
    class=unavailable
    out=30
    ;;
  *)
    class=error
    out=20
    ;;
esac
printf 'adapter: tool=%s status=%s class=%s\n' "$1" "$rc" "$class" >&2
exit "$out"
