#!/bin/sh
# proc-net-tcp.sh [FILE]: decode a /proc/net/tcp style file (default /proc/net/tcp).
# Prints one line per socket: STATE LOCAL REMOTE rx=N tx=N, with N in decimal.
# The kernel prints an IPv4 address as the %08X of a __be32 read as a host-order integer
# (net/ipv4/tcp_ipv4.c, get_tcp4_sock), so on a little-endian host the bytes appear reversed.
# This decoder assumes a little-endian host; the fixture test does not depend on the host.
# AWK selects the awk command (it may be "busybox awk"); the hex parser avoids strtonum.
file=${1-/proc/net/tcp}
# shellcheck disable=SC2016,SC2086,SC2248 # AWK may hold a command plus its first argument; $n are awk fields
${AWK:-awk} '
function hex(s,    i, n, c) {
  n = 0
  s = toupper(s)
  for (i = 1; i <= length(s); i++) {
    c = index("0123456789ABCDEF", substr(s, i, 1)) - 1
    n = n * 16 + c
  }
  return n
}
function ip4(h) {
  return hex(substr(h, 7, 2)) "." hex(substr(h, 5, 2)) "." hex(substr(h, 3, 2)) "." hex(substr(h, 1, 2))
}
function endpoint(s,    a) {
  split(s, a, ":")
  return ip4(a[1]) ":" hex(a[2])
}
BEGIN {
  n = split("ESTAB SYN-SENT SYN-RECV FIN-WAIT-1 FIN-WAIT-2 TIME-WAIT CLOSE CLOSE-WAIT LAST-ACK LISTEN CLOSING NEW-SYN-RECV", names, " ")
}
NR > 1 {
  split($5, q, ":")
  st = hex($4)
  printf "%s %s %s rx=%d tx=%d\n", (st >= 1 && st <= n) ? names[st] : "UNKNOWN", endpoint($2), endpoint($3), hex(q[2]), hex(q[1])
}
' "$file"
