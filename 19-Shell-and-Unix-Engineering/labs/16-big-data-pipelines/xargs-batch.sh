#!/bin/sh
# xargs-batch.sh MODE [ARG...]: how xargs turns a stream into command lines.
#   batches N PER   N arguments, at most PER per command line: print one argument count per exec
#   words           'a b' and 'c' on two lines, default delimiting: print one <word> per argument
#   nul             the same two items NUL-delimited with -0: print one <item> per argument
#   empty           empty input, no -r: print what the utility printed
#   empty-r         empty input with -r: print what the utility printed
#   fail            two items, the utility fails on each: print the xargs exit status
# The utility run by xargs is always an external sh (or printf), so every argument costs one exec per batch.
set -u

mode=${1:-}
case $mode in
  batches)
    awk -v n="$2" 'BEGIN { for (i = 1; i <= n; i++) print "arg" i }' \
      | xargs -n "$3" sh -c 'echo $#' sh
    ;;
  words)
    printf '%s\n' 'a b' c | xargs -n 1 printf '<%s>\n'
    ;;
  nul)
    printf '%s\0' 'a b' c | xargs -0 -n 1 printf '<%s>\n'
    ;;
  empty)
    : | xargs echo ran
    ;;
  empty-r)
    : | xargs -r echo ran
    ;;
  fail)
    printf '%s\n' x y | xargs -n 1 false
    echo "status=$?"
    ;;
  *)
    echo "usage: xargs-batch.sh batches N PER | words | nul | empty | empty-r | fail" >&2
    exit 2
    ;;
esac
