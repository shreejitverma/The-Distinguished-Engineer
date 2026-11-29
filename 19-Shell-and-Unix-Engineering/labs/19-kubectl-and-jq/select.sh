#!/bin/sh
# select.sh MODE NAME: print the names of pods whose name equals NAME.
#   interp   NAME is spliced into the jq program text      (NAME can rewrite the program)
#   arg      NAME is passed with --arg and read as $name   (NAME is always a string)
mode=${1:?usage: select.sh interp|arg NAME}
name=${2?usage: select.sh interp|arg NAME}
case $mode in
  interp)
    kubectl get pods -o json | jq -r ".items[] | select(.metadata.name == \"$name\") | .metadata.name"
    ;;
  arg)
    kubectl get pods -o json | jq -r --arg name "$name" '.items[] | select(.metadata.name == $name) | .metadata.name'
    ;;
  *)
    printf 'unknown mode %s\n' "$mode" >&2
    exit 64
    ;;
esac
