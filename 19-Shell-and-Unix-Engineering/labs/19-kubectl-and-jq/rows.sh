#!/bin/sh
# rows.sh MODE: print "name|owner|ip" for every pod, reading jq's @tsv output with read.
# Pod web-1 has no owner annotation and pod job-x has no podIP, so two rows contain a missing field.
#   tsv-bad    @tsv with a tab IFS: tab is IFS white space, so an empty field collapses and columns shift
#   tsv-good   same, but every missing field is replaced by "-" in jq before it reaches the shell
mode=${1:?usage: rows.sh tsv-bad|tsv-good}
tab=$(printf '\t')
case $mode in
  tsv-bad)
    expr='.items[] | [.metadata.name, .metadata.annotations.owner, .status.podIP] | @tsv'
    ;;
  tsv-good)
    expr='.items[] | [.metadata.name, (.metadata.annotations.owner // "-"), (.status.podIP // "-")] | @tsv'
    ;;
  *)
    printf 'unknown mode %s\n' "$mode" >&2
    exit 64
    ;;
esac
kubectl get pods -o json | jq -r "$expr" | while IFS=$tab read -r name owner ip; do
  printf '%s|%s|%s\n' "$name" "$owner" "$ip"
done
