#!/bin/sh
# dnslab.sh: build and drive the lab's toy DNS server and getaddrinfo probe.
#
#   dnslab.sh build BINDIR          compile dnsd and gai into BINDIR with ${CC:-cc}
#   dnslab.sh start BINDIR DIR      start dnsd (lifetime 60 s); wait until DIR/port exists
#   dnslab.sh stop DIR              kill the server named in DIR/pid
#   dnslab.sh dig DIR ARG...        run dig against the server in DIR, with HOME=DIR so no ~/.digrc applies
#   dnslab.sh qnames DIR            print the qname of every logged query, in arrival order
#   dnslab.sh field DIR NAME        print field NAME (for example proto or tc) of every logged query
set -u

here=$(cd "$(dirname "$0")" && pwd)
cmd=${1:-}
[ "$#" -gt 0 ] && shift

case $cmd in
  build)
    bindir=$1
    mkdir -p "$bindir"
    for prog in dnsd gai; do
      if [ ! -x "$bindir/$prog" ]; then
        "${CC:-cc}" -std=c11 -D_DEFAULT_SOURCE -Wall -Wextra -Werror -O1 -o "$bindir/$prog" "$here/$prog.c" || exit 1
      fi
    done
    ;;
  start)
    bindir=$1
    dir=$2
    "$0" build "$bindir" || exit 1
    mkdir -p "$dir"
    rm -f "$dir/port" "$dir/pid" "$dir/queries.log"
    "$bindir/dnsd" "$dir" 60 || exit 1
    tries=0
    while [ ! -s "$dir/port" ]; do
      tries=$((tries + 1))
      [ "$tries" -lt 100 ] || {
        echo "dnsd did not publish a port" >&2
        exit 1
      }
      sleep 0.1
    done
    cat "$dir/port"
    ;;
  stop)
    dir=$1
    if [ -s "$dir/pid" ]; then
      pid=$(cat "$dir/pid")
      kill "$pid" 2>/dev/null
    fi
    exit 0
    ;;
  dig)
    dir=$1
    shift
    port=$(cat "$dir/port") || exit 1
    HOME=$dir exec dig @127.0.0.1 -p "$port" "$@"
    ;;
  qnames)
    "$0" field "$1" qname
    ;;
  field)
    awk -v key="$2" '{ for (i = 1; i <= NF; i++) { split($i, kv, "="); if (kv[1] == key) print kv[2] } }' "$1/queries.log"
    ;;
  *)
    echo "usage: dnslab.sh build|start|stop|dig|qnames|field ..." >&2
    exit 2
    ;;
esac
