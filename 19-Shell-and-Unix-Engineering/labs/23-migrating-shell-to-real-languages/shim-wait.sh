#!/bin/sh
# shim-wait.sh ARG...: the naive wrapper, kept as the counter-example to shim.sh.
# It runs the new program as a child and then exits with `$?`, so a signal death becomes an exit code.
"${TOOL_NEW:?shim-wait: TOOL_NEW is not set}" "$@"
exit $?
