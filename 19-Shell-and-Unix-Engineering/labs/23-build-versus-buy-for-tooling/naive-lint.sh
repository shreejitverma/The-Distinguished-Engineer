#!/bin/sh
# naive-lint.sh: the build-it-yourself linter, kept small on purpose to show what grep cannot know.
# It flags every line with a $name that is not directly preceded by a double quote or a backslash.
# It has no notion of quoting state, comments, or ${name} forms, so it is wrong in both directions.
# Usage: naive-lint.sh FILE
# Prints LINE:TEXT for each flagged line.
# Exit: 0 nothing flagged, 1 something flagged, 2 usage error or unreadable file.
if [ "$#" -ne 1 ]; then
  echo "usage: naive-lint.sh FILE" >&2
  exit 2
fi
if grep -n -E -e '(^|[^"\\])\$[A-Za-z_]' -- "$1"; then
  exit 1
else
  rc=$?
fi
if [ "$rc" -eq 1 ]; then
  exit 0
fi
exit 2
