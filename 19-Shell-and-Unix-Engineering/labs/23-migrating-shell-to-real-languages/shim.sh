#!/bin/sh
# shim.sh ARG...: the strangler entry point that callers keep invoking.
# TOOL_IMPL selects the implementation (default new); TOOL_LEGACY and TOOL_NEW name the programs.
# It replaces itself with the chosen program, so the caller sees that program's own wait status.
case ${TOOL_IMPL:-new} in
  legacy) exec "${TOOL_LEGACY:?shim: TOOL_LEGACY is not set}" "$@" ;;
  new) exec "${TOOL_NEW:?shim: TOOL_NEW is not set}" "$@" ;;
  *)
    printf 'shim: unknown TOOL_IMPL %s\n' "$TOOL_IMPL" >&2
    exit 64
    ;;
esac
