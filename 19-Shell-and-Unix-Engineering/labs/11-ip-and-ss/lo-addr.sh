#!/bin/sh
# lo-addr.sh: print the first IPv4 address (with prefix length) on the loopback device.
# -o puts each address on one line, which keeps the awk field positions fixed.
line=$(ip -o -4 address show dev lo) || exit 1
printf '%s\n' "$line" | awk 'NR == 1 { print $4 }'
