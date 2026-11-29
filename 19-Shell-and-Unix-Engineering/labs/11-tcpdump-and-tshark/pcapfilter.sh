#!/bin/sh
# pcapfilter.sh FILE EXPR
# Print how many packets of the savefile FILE the pcap filter expression EXPR selects, by reading
# it with tcpdump. EXPR is one argument, passed after "--" the way tcpdump(1) recommends, so the
# shell never sees its brackets, ampersands or parentheses a second time. A tcpdump failure is a
# failure of this script, never a count of zero.
set -eu

file=${1:?usage: pcapfilter.sh FILE EXPR}
expr=${2:?usage: pcapfilter.sh FILE EXPR}

out=$(tcpdump -n -r "$file" -- "$expr" 2>/dev/null) || {
  echo "pcapfilter: tcpdump rejected the filter or the file: $expr" >&2
  exit 1
}
if [ -z "$out" ]; then
  echo 0
else
  printf '%s\n' "$out" | wc -l | tr -d ' '
fi
