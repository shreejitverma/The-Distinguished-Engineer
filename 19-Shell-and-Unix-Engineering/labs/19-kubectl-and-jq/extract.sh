#!/bin/sh
# extract.sh MODE: get the annotation "note" of the hostile fixture's items into positional parameters or lines.
# Run from a scratch directory: the sh-unsafe mode runs "touch PWNED" there on purpose.
#   sh-safe     eval "set -- $words" with words from jq '[...] | @sh'       values stay data
#   sh-unsafe   eval "set -- $words" with words from jq '[...] | join(" ")' values become code (demonstration only)
#   lines       one "read -r" per line                                      an embedded newline splits one value in two
#   nul         jq --raw-output0 | xargs -0                                 exact values
# The data modes print "N args:" and each value in angle brackets, through showargs.sh.
mode=${1:?usage: extract.sh sh-safe|sh-unsafe|lines|nul}
here=${0%/*}
show=$here/../common/showargs.sh
note='.items[].metadata.annotations.note'
pick='.items[] | select(.metadata.name == "a" or .metadata.name == "e") | .metadata.annotations.note'
KUBECTL_FIXTURE=hostile
export KUBECTL_FIXTURE
case $mode in
  sh-safe)
    json=$(kubectl get pods -o json) || exit 1
    words=$(printf '%s\n' "$json" | jq -r "[$note] | @sh") || exit 1
    eval "set -- $words"
    sh "$show" "$@"
    ;;
  sh-unsafe)
    json=$(kubectl get pods -o json) || exit 1
    words=$(printf '%s\n' "$json" | jq -r "[$pick] | join(\" \")") || exit 1
    eval "set -- $words"
    sh "$show" "$@"
    ;;
  lines)
    n=0
    kubectl get pods -o json | jq -r "$note" | while IFS= read -r line; do
      n=$((n + 1))
      printf 'line %d: <%s>\n' "$n" "$line"
    done
    ;;
  nul)
    kubectl get pods -o json | jq --raw-output0 "$note" | xargs -0 sh "$show"
    ;;
  *)
    printf 'unknown mode %s\n' "$mode" >&2
    exit 64
    ;;
esac
