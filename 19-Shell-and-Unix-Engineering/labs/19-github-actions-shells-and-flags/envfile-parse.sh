#!/bin/sh
# envfile-parse: model of the runner's parser for GITHUB_ENV, GITHUB_OUTPUT and GITHUB_STATE
# files (EnvFileKeyValuePairs in src/Runner.Worker/FileCommandManager.cs, main branch, fetched
# 2026-11-29). Simplified model for completed LF files: no BOM or CRLF handling, and the
# GITHUB_ENV block list (NODE_OPTIONS) is not applied.
# A blank line is skipped. The earlier of "=" and "<<" on a line picks the form. NAME=VALUE is one
# pair. NAME<<DELIM collects lines until one equals DELIM exactly. Anything else is an error, and
# pairs found before an error are still printed, as the runner applies them lazily.
# Usage: envfile-parse.sh FILE
# Prints one NAME=<value> line per pair, with each newline in a value shown as a backslash-n.
# A parse error is printed as the last line of standard output, as "error: ...", so the order of
# the pairs and the error is deterministic.
# Exit status: 0 on success, 1 on a parse error, 2 on a usage error or failed tail read.

if [ "$#" -ne 1 ]; then
  printf '%s\n' 'usage: envfile-parse.sh FILE' >&2
  exit 2
fi
file=$1

# The dot preserves a trailing LF through command substitution. POSIX awk discards record separators.
last=$(tail -c 1 <"$file" && printf '.') || exit 2
case $last in
  '
'.) terminated=1 ;;
  *) terminated=0 ;;
esac

awk -v terminated="$terminated" '
  function emit(k, v,   out, p) {
    out = ""
    while ((p = index(v, "\n")) > 0) {
      out = out substr(v, 1, p - 1) "\\n"
      v = substr(v, p + 1)
    }
    printf "%s=<%s>\n", k, out v
  }
  { line[NR] = $0 }
  END {
    n = NR
    i = 1
    err = ""
    while (i <= n && err == "") {
      l = line[i++]
      if (l == "") continue
      eq = index(l, "=")
      hd = index(l, "<<")
      if (eq > 0 && (hd == 0 || eq < hd)) {
        emit(substr(l, 1, eq - 1), substr(l, eq + 1))
      } else if (hd > 0 && (eq == 0 || hd < eq)) {
        key = substr(l, 1, hd - 1)
        delim = substr(l, hd + 2)
        if (key == "" || delim == "") {
          err = "name and delimiter must not be empty: " l
          continue
        }
        val = ""
        first = 1
        found = 0
        while (i <= n) {
          t = line[i++]
          if (t == delim) { found = 1; break }
          if (i > n && !terminated) {
            err = "EOF marker missing new line"
            break
          }
          val = first ? t : val "\n" t
          first = 0
        }
        if (err != "") continue
        if (!found) {
          err = "matching delimiter not found: " delim
          continue
        }
        emit(key, val)
      } else {
        err = "invalid format: " l
      }
    }
    if (err != "") {
      print "error: " err
      exit 1
    }
  }
' <"$file"
