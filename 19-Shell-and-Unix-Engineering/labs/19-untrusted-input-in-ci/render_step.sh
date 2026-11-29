#!/bin/sh
# render_step.sh: a simplified model of how the Actions runner turns a step template into a script.
# It is not the runner's code. It models one documented property: every ${{ NAME }} is replaced by
# its value as plain text, before any shell parses the result, with no quoting or escaping.
# Usage: render_step.sh TEMPLATE OUTFILE NAME VALUE
# Example: render_step.sh step.tpl step.sh github.head_ref 'main'
set -eu
if [ "$#" -ne 4 ]; then
  echo "usage: render_step.sh TEMPLATE OUTFILE NAME VALUE" >&2
  exit 2
fi
# The value travels in the environment because awk -v would process backslash escapes in it.
LAB_TPL_NAME=$3 LAB_TPL_VALUE=$4 awk '
  BEGIN { name = ENVIRON["LAB_TPL_NAME"]; value = ENVIRON["LAB_TPL_VALUE"] }
  {
    line = $0
    out = ""
    while ((start = index(line, "${{")) > 0) {
      rest = substr(line, start + 3)
      stop = index(rest, "}}")
      if (stop == 0) break
      expr = substr(rest, 1, stop - 1)
      gsub(/^ +| +$/, "", expr)
      out = out substr(line, 1, start - 1)
      if (expr == name) out = out value
      else out = out substr(line, start, stop + 4)
      line = substr(rest, stop + 2)
    }
    print out line
  }
' "$1" >"$2"
