#!/bin/sh
# capture.sh MODE: list pod names three ways and exit with the status of the whole operation.
#   naive     kubectl ... | jq ...                    (status is jq's alone)
#   pipefail  set -o pipefail; same pipeline          (status 3 if the shell has no pipefail)
#   capture   json=$(kubectl ...) || fail; then jq    (portable, no pipefail needed)
# The kubectl on PATH decides what the left side does; the lab puts bin/ first.
# shellcheck disable=SC3040 # pipefail is probed before use and is in POSIX.1-2024 (XCU 2.9.2)
mode=${1:?usage: capture.sh naive|pipefail|capture}
case $mode in
  naive)
    kubectl get pods -o json | jq -r '.items[].metadata.name'
    ;;
  pipefail)
    if ! (set -o pipefail) 2>/dev/null; then
      printf 'no pipefail\n' >&2
      exit 3
    fi
    set -o pipefail
    kubectl get pods -o json | jq -r '.items[].metadata.name'
    ;;
  capture)
    json=$(kubectl get pods -o json) || {
      printf 'capture: kubectl failed\n' >&2
      exit 1
    }
    printf '%s\n' "$json" | jq -r '.items[].metadata.name'
    ;;
  *)
    printf 'unknown mode %s\n' "$mode" >&2
    exit 64
    ;;
esac
