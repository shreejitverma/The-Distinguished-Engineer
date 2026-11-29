#!/bin/sh
# port-open.sh PORT: exit 0 if a TCP socket is listening on PORT, 1 if not, 2 on usage or ss failure.
# ss exits 0 whether or not the filter matched, so the answer must come from its output.
[ "$#" -eq 1 ] || {
  echo "usage: port-open.sh PORT" >&2
  exit 2
}
out=$(ss -H -t -l -n "sport = :$1") || exit 2
[ -n "$out" ]
