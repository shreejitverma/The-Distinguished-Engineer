#!/bin/sh
# LeetCode 194 with cut and paste: one pass over the file per column.
# It reads the file once per column, so it needs a regular file, never a pipe.
# usage: transpose-file-paste.sh FILE
if [ "$#" -ne 1 ]; then
  echo "usage: transpose-file-paste.sh FILE" >&2
  exit 2
fi
cols=$(head -n 1 <"$1" | awk '{ print NF }')
i=1
while [ "$i" -le "${cols:-0}" ]; do
  cut -d ' ' -f "$i" <"$1" | paste -s -d ' ' -
  i=$((i + 1))
done
