#!/bin/sh
# diffcheck.sh [FILE]: whitespace and newline checks on the added lines of a unified diff (stdin by default).
# Like git diff --check, it reports only lines the patch adds: trailing whitespace, a space before a tab
# in the indent, and an added last line with no newline. It follows the hunk line counts from the
# "@@ -a,b +c,d @@" headers, so an added line whose text starts with "++ " is not mistaken for a file header.
# Output is FILE:LINE: message, with LINE counted in the new file. Exit status: 0 clean, 1 findings.
# "${1+"$@"}" rather than "$@": posh 0.14.1 aborts on an empty "$@" under set -u.
set -u

awk '
  function report(l, msg) {
    printf "%s:%d: %s\n", file, l, msg
    bad++
  }
  /^\\/ {
    if (prev == "+") report(newline - 1, "no newline at end of file")
    next
  }
  oldrem <= 0 && newrem <= 0 && /^\+\+\+ / {
    file = substr($0, 5)
    sub("\t.*", "", file)
    next
  }
  oldrem <= 0 && newrem <= 0 && /^@@ / {
    split(substr($2, 2), o, ",")
    split(substr($3, 2), p, ",")
    oldrem = (o[2] == "") ? 1 : (o[2] + 0)
    newrem = (p[2] == "") ? 1 : (p[2] + 0)
    newline = p[1] + 0
    next
  }
  oldrem > 0 || newrem > 0 {
    c = substr($0, 1, 1)
    text = substr($0, 2)
    if (c == "+") {
      if (text ~ "[ \t]$") report(newline, "trailing whitespace")
      if (text ~ "^\t* +\t") report(newline, "space before tab in indent")
      newrem--
      newline++
    } else if (c == "-") {
      oldrem--
    } else {
      oldrem--
      newrem--
      newline++
    }
    prev = c
  }
  END {
    if (!bad) print "diffcheck: ok"
    exit (bad > 0 ? 1 : 0)
  }' ${1+"$@"}
