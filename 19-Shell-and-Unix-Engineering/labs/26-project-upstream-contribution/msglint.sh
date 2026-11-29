#!/bin/sh
# msglint.sh [-s] FILE: check a commit message against the rules the project guides state.
#   - subject "area: summary", at most 72 columns, no trailing full stop (coreutils HACKING, git SubmittingPatches)
#   - second line blank, a body that explains the change
#   - every body line at most 72 columns (coreutils HACKING), except a Fixes: tag (kernel submitting-patches)
#   - no trailing whitespace
#   - a Fixes: tag is "Fixes: <12 or more hex digits> (\"subject\")" (kernel submitting-patches)
#   - with -s, the last line is "Signed-off-by: Name <address>" (Developer Certificate of Origin)
# Exit status: 0 clean, 1 findings, 2 usage error.
set -u

sob=0
if [ "${1-}" = -s ]; then
  sob=1
  shift
fi
if [ "$#" -ne 1 ] || [ ! -r "$1" ]; then
  echo "usage: msglint.sh [-s] FILE" >&2
  exit 2
fi

awk -v sob="$sob" -v maxlen=72 '
  function err(n, msg) {
    printf "msglint: line %d: %s\n", n, msg
    bad++
  }
  { line[NR] = $0 }
  END {
    if (NR == 0) {
      err(1, "empty message")
    } else {
      subject = line[1]
      if (subject !~ "^[a-z0-9][A-Za-z0-9._+,/ -]*: [^ ]") err(1, "subject must look like \"area: summary\"")
      if (length(subject) > maxlen) err(1, "subject is longer than " maxlen " columns")
      if (subject ~ "[.]$") err(1, "subject ends with a full stop")
      if (NR >= 2 && line[2] != "") err(2, "second line must be blank")
      body = 0
      for (i = 3; i <= NR; i++) if (line[i] != "") body = 1
      if (!body) err(3, "missing body: explain why the change is needed")
      for (i = 1; i <= NR; i++) {
        if (line[i] ~ "[ \t]$") err(i, "trailing whitespace")
        if (line[i] ~ "^Fixes:") {
          split(line[i], f, " ")
          if (line[i] !~ "^Fixes: [0-9a-f]+ \\(\".+\"\\)$" || length(f[2]) < 12)
            err(i, "Fixes: tag must be: Fixes: <12 or more hex digits> (\"subject\")")
        } else if (i > 1 && length(line[i]) > maxlen) {
          err(i, "line is longer than " maxlen " columns")
        }
      }
      last = NR
      while (last > 0 && line[last] == "") last--
      if (sob && line[last] !~ "^Signed-off-by: [^<>]+ <[^<> ]+@[^<> ]+>$")
        err(last, "last line must be Signed-off-by: Name <address>")
    }
    if (!bad) print "msglint: ok"
    exit (bad > 0 ? 1 : 0)
  }' "$1"
