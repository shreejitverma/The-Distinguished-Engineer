#!/bin/sh
# Reproduces the shape of the Steam for Linux steam.sh defect and two fixes.
# usage: purge.sh unsafe|guarded|marker
# RM_CMD must name the lab recorder. There is no default delete command.
mode=${1:-}
[ -n "${RM_CMD:-}" ] || {
  echo "purge: RM_CMD must name the argument recorder" >&2
  exit 2
}
# From steam.sh: when $0 has no slash, "${0%/*}" is $0 itself, cd fails, and ROOT is empty.
ROOT="$(cd "${0%/*}" && echo "$PWD")"
case $mode in
  unsafe)
    # shellcheck disable=SC2115 # the defect under study: ROOT can be empty, so this is /*
    "$RM_CMD" -rf "$ROOT/"*
    ;;
  guarded)
    "$RM_CMD" -rf "${ROOT:?ROOT is empty, refusing to delete}/"*
    ;;
  marker)
    if [ ! -f "$ROOT/.managed-by-purge" ]; then
      echo "purge: $ROOT has no marker file, refusing" >&2
      exit 3
    fi
    "$RM_CMD" -rf "${ROOT:?ROOT is empty, refusing to delete}/"*
    ;;
  *)
    echo "usage: purge.sh unsafe|guarded|marker" >&2
    exit 2
    ;;
esac
