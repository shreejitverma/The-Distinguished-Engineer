#!/bin/sh
# envfile.sh FILE: a simplified model of how the runner reads GITHUB_OUTPUT and GITHUB_ENV files.
# It follows EnvFileKeyValuePairs in actions/runner src/Runner.Worker/FileCommandManager.cs as read
# on 2026-11-29: skip empty lines; a line is NAME=VALUE when "=" comes before any "<<", and
# NAME<<DELIM when "<<" comes first; a heredoc value runs to the next line equal to DELIM.
# Prints one "NAME<TAB>VALUE" line per record, with a newline inside a value shown as <LF>.
# Exits 1 on a malformed record, like the runner's exceptions.
set -eu
if [ "$#" -ne 1 ]; then
  echo "usage: envfile.sh FILE" >&2
  exit 2
fi
awk '
  function show(v) { gsub(/\n/, "<LF>", v); return v }
  indel {
    if ($0 == delim) {
      printf "%s\t%s\n", key, show(val)
      indel = 0
    } else {
      val = (nlines++ ? val "\n" : "") $0
    }
    next
  }
  $0 == "" { next }
  {
    eq = index($0, "=")
    hd = index($0, "<<")
    if (eq > 0 && (hd == 0 || eq < hd)) {
      printf "%s\t%s\n", substr($0, 1, eq - 1), show(substr($0, eq + 1))
    } else if (hd > 0) {
      key = substr($0, 1, hd - 1)
      delim = substr($0, hd + 2)
      if (key == "" || delim == "") { print "envfile: invalid format: " $0 > "/dev/stderr"; bad = 1; exit 1 }
      val = ""
      nlines = 0
      indel = 1
    } else {
      print "envfile: invalid format: " $0 > "/dev/stderr"
      bad = 1
      exit 1
    }
  }
  END {
    if (bad) exit 1
    if (indel) { print "envfile: matching delimiter not found: " delim > "/dev/stderr"; exit 1 }
  }
' "$1"
