#!/bin/sh
# shape.sh MODE: print names from "kubectl get" whether the result is one object or a List.
#   naive   .items[].metadata.name                        (breaks on a single object)
#   robust  (if .kind == "List" then .items[] else . end)  (handles both)
mode=${1:?usage: shape.sh naive|robust}
case $mode in
  naive)
    kubectl get pods -o json | jq -r '.items[].metadata.name'
    ;;
  robust)
    kubectl get pods -o json | jq -r '(if .kind == "List" then .items[] else . end) | .metadata.name'
    ;;
  *)
    printf 'unknown mode %s\n' "$mode" >&2
    exit 64
    ;;
esac
