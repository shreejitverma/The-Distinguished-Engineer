#!/bin/sh
# LeetCode 195 with only the shell's read builtin: no process besides the shell itself.
# `|| [ -n "$line" ]` keeps an unterminated last line, which read reports as failure.
# usage: tenth-line-read.sh FILE [N]
if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  echo "usage: tenth-line-read.sh FILE [N]" >&2
  exit 2
fi
n=${2-10}
i=0
while IFS= read -r line || [ -n "$line" ]; do
  i=$((i + 1))
  if [ "$i" -eq "$n" ]; then
    printf '%s\n' "$line"
    break
  fi
done <"$1"
