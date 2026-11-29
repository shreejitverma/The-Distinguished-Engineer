#!/bin/sh
# route-dev.sh DEST: print the output device the kernel would use to reach DEST (ip route get).
# "ip route get" asks the kernel to resolve a route (policy rules included); "ip route show"
# only lists one table and cannot tell you what a packet would do.
[ "$#" -eq 1 ] || {
  echo "usage: route-dev.sh DEST" >&2
  exit 2
}
line=$(ip -o route get "$1") || exit 1
printf '%s\n' "$line" | awk '{ for (i = 1; i < NF; i++) if ($i == "dev") { print $(i + 1); exit } }'
