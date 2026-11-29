#!/bin/sh
# loadavg_parse: read text on stdin and print the first load-average triple it holds as "L1 L5 L15".
# Understands the formats of /proc/loadavg, procps uptime and top ("load average: a, b, c"),
# macOS uptime ("load averages: a b c"), macOS top ("Load Avg: a, b, c") and BusyBox top ("Load average: a b c ...").
# Exit status: 0 found, 1 no load-average text, 2 a triple with a non-dot decimal separator.
# A locale that prints "0,10" makes the commas ambiguous, so the parser refuses it instead of guessing:
# run the tool under test with LC_ALL=C.
# Usage: uptime | loadavg_parse.sh
set -eu

awk '
function dotnum(s) { return s ~ /^[0-9]+\.[0-9][0-9]*$/ }
{
  line = $0
  low = tolower(line)
  rest = ""
  if (match(low, /load averages?:/)) {
    rest = substr(line, RSTART + RLENGTH)
  } else if (match(low, /load avg:/)) {
    rest = substr(line, RSTART + RLENGTH)
  } else if (line ~ /^[0-9][0-9.,]* [0-9][0-9.,]* [0-9][0-9.,]* [0-9]+\/[0-9]+ [0-9]+$/) {
    rest = line
  } else {
    next
  }
  gsub(/[ \t]+/, " ", rest)
  sub(/^ /, "", rest)
  # a comma followed by a space is a field separator; a digit-comma-digit is a decimal comma
  if (rest ~ /[0-9],[0-9]/) { bad = 1; exit }
  gsub(/, /, " ", rest)
  gsub(/,$/, "", rest)
  n = split(rest, f, " ")
  if (n < 3) next
  if (!(dotnum(f[1]) && dotnum(f[2]) && dotnum(f[3]))) { bad = 1; exit }
  printf "%s %s %s\n", f[1], f[2], f[3]
  found = 1
  exit
}
END {
  if (bad) exit 2
  if (!found) exit 1
}'
