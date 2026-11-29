#!/bin/sh
# status.sh MODE: act on kubectl commands whose exit status carries information.
#   diff-naive   set -e; kubectl diff; echo done          (exit 1 means "changes", and kills the script)
#   diff         classify kubectl diff: 0 none, 1 changes, other error
#   can-i        classify kubectl auth can-i: 0 allowed, 1 denied
mode=${1:?usage: status.sh diff-naive|diff|can-i}
case $mode in
  diff-naive)
    set -e
    kubectl diff -f deploy.yaml >/dev/null
    printf 'done\n'
    ;;
  diff)
    rc=0
    kubectl diff -f deploy.yaml >/dev/null || rc=$?
    case $rc in
      0) printf 'no changes\n' ;;
      1) printf 'changes found\n' ;;
      *)
        printf 'diff failed with status %d\n' "$rc"
        exit "$rc"
        ;;
    esac
    ;;
  can-i)
    if kubectl auth can-i get pods >/dev/null; then
      printf 'allowed\n'
    else
      printf 'denied\n'
    fi
    ;;
  *)
    printf 'unknown mode %s\n' "$mode" >&2
    exit 64
    ;;
esac
