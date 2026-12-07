#!/bin/sh
# kcmdline.sh CMDLINE
#
# Split a kernel command line into words the way the kernel does, and print one word per line
# as init would later see it: "name" or "name=value", with the double quotes removed.
# Port of next_arg() in lib/cmdline.c plus the "=" repair in repair_env_string() (init/main.c):
# whitespace separates words except inside double quotes, a quote at the start of a word or of a
# value is dropped together with its closing quote, and the first "=" splits name from value.
# Set AWK to choose the awk implementation (default awk); the program uses only POSIX awk.

set -eu

if [ "$#" -ne 1 ]; then
  echo "usage: kcmdline.sh CMDLINE" >&2
  exit 2
fi

# The text travels in the environment: "awk -v" would interpret backslash escapes in it.
cmdline=$1
case ${AWK:-awk} in
  'busybox awk') set -- busybox awk ;;
  *) set -- "${AWK:-awk}" ;;
esac
KCMDLINE=$cmdline "$@" '
function isspace(c) { return c == " " || c == "\t" || c == "\n" || c == "\v" || c == "\f" || c == "\r" }
BEGIN {
  s = ENVIRON["KCMDLINE"]
  n = length(s)
  p = 1
  while (p <= n && isspace(substr(s, p, 1))) p++
  while (p <= n) {
    quoted = 0
    inq = 0
    if (substr(s, p, 1) == "\"") { p++; inq = 1; quoted = 1 }
    start = p
    equals = 0
    for (i = 0; start + i <= n; i++) {
      c = substr(s, start + i, 1)
      if (isspace(c) && !inq) break
      if (equals == 0 && c == "=") equals = i
      if (c == "\"") inq = !inq
    }
    tok = substr(s, start, i)
    last = substr(tok, length(tok), 1)
    stripped = 0
    if (equals == 0) {
      out = tok
    } else {
      name = substr(tok, 1, equals)
      val = substr(tok, equals + 2)
      if (substr(val, 1, 1) == "\"") {
        val = substr(val, 2)
        if (last == "\"") { val = substr(val, 1, length(val) - 1); stripped = 1 }
      }
      out = name "=" val
    }
    if (quoted && i > 0 && last == "\"" && !stripped) out = substr(out, 1, length(out) - 1)
    print out
    p = start + i + 1
    while (p <= n && isspace(substr(s, p, 1))) p++
  }
}'
