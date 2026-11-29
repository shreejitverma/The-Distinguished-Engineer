#!/bin/sh
# Test helper: write 300000 lines (3,488,895 bytes, far more than a pipe holds) to stdout,
# then create the marker file named by $1. The marker exists only if every write succeeded,
# that is, only if the reader at the other end of the pipe stayed open until the end.
# usage: producer.sh MARKER
if [ "$#" -ne 1 ]; then
  echo "usage: producer.sh MARKER" >&2
  exit 2
fi
awk -v marker="$1" '
BEGIN {
  for (i = 1; i <= 300000; i++) print "Line " i
  print "finished" > marker
  close(marker)
}
'
