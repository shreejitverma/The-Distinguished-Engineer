#!/bin/sh
# sockq.sh PORT: print "STATE RECVQ SENDQ" for every TCP socket whose local port is PORT, sorted.
# Uses ss(8) with -H (no header), -t (one socket table, so no Netid column), -a (all states), -n.
# Set PROC_ROOT=/proc to make ss read /proc/net/tcp instead of asking the kernel over netlink.
[ "$#" -eq 1 ] || {
  echo "usage: sockq.sh PORT" >&2
  exit 2
}
rows=$(ss -H -t -a -n "sport = :$1") || exit 1
printf '%s\n' "$rows" | awk 'NF { print $1, $2, $3 }' | sort
