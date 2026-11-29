#!/bin/sh
# sort_arg.sh MODE NAME: sort stdin with NAME as the operand, the way a step passes an untrusted
# value (a branch, a label, a file name) to a utility.
#   bare     sort NAME: a NAME that starts with "-" is read as an option
#   guarded  sort -- NAME: Guideline 10 of POSIX XBD 12.2 ends option parsing
# Prints stdin sorted, or nothing and a nonzero status when NAME is not a readable file.
set -eu
if [ "$#" -ne 2 ]; then
  echo "usage: sort_arg.sh MODE NAME" >&2
  exit 2
fi
case $1 in
  bare) sort "$2" 2>/dev/null ;;
  guarded) sort -- "$2" 2>/dev/null ;;
  *)
    echo "sort_arg: unknown mode $1" >&2
    exit 2
    ;;
esac
