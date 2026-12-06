#!/bin/sh
# holder-probe.sh HOLDER MODE [ARG...]: start the C helper in the background, wait for its READY
# line, ask lsof about it, then kill it.
#   fds N         count the numeric descriptors lsof lists for a process holding N + 3 of them
#   unlinked SIZE find an unlinked SIZE-byte file with +L1
#   listen        find a listening TCP socket by port, and show -a (AND) against the default OR
# Scratch space comes from mktemp -d under $TMPDIR, which the caller must set.
holder=$1
mode=$2
shift 2
work=$(mktemp -d "${TMPDIR:?TMPDIR must name a scratch directory}/lsof-probe.XXXXXX") || exit 2
pid=
cleanup() {
  if [ -n "$pid" ]; then
    kill "$pid" 2>/dev/null
    { wait "$pid"; } 2>/dev/null
  fi
  rm -rf "$work"
}
trap cleanup EXIT
mkdir "$work/data"
if [ "$mode" = unlinked ]; then
  set -- "$work/data" "$@"
fi
(exec "$holder" "$mode" "$@" >"$work/out" 2>&1) &
pid=$!
tries=0
until grep -q '^READY$' "$work/out" 2>/dev/null; do
  tries=$((tries + 1))
  if [ "$tries" -gt 100 ]; then
    echo "holder did not become ready" >&2
    exit 3
  fi
  /bin/sleep 0.1
done
field() {
  awk -v k="$1" '$1 == k { print $2; exit }' "$work/out"
}
reported=$(field PID)
if [ "$reported" != "$pid" ]; then
  echo "pid mismatch" >&2
  exit 3
fi
case $mode in
  fds)
    listing=$(lsof -nP -p "$pid" -F f) || exit 3
    n=$(printf '%s\n' "$listing" | awk '/^f[0-9]+$/ { c++ } END { print c + 0 }') || exit 3
    echo "lsof-numeric-fds=$n"
    if [ -d "/proc/$pid/fd" ]; then
      set -- "/proc/$pid/fd"/*
      echo "proc-fds=$#"
    fi
    ;;
  unlinked)
    fd=$(field FD)
    listing=$(lsof -nP +L1 -a -p "$pid" -d "$fd" -F ksn) || exit 3
    printf '%s\n' "$listing" | awk '
      /^k/ { print "link-count=" substr($0, 2) }
      /^s/ { print "size=" substr($0, 2) }
      /^n/ { if ($0 ~ / \(deleted\)$/) print "lsof-name-deleted=yes"; else print "lsof-name-deleted=no" }'
    named=no
    names=$(find "$work/data" ! -path "$work/data" -print) || exit 3
    if [ -n "$names" ]; then named=yes; fi
    echo "named-in-dir=$named"
    if [ -d "/proc/$pid/fd" ]; then
      target=$(readlink "/proc/$pid/fd/$fd") || exit 3
      case $target in
        *" (deleted)") echo "proc-link-deleted=yes" ;;
        *) echo "proc-link-deleted=no" ;;
      esac
      size=$(wc -c <"/proc/$pid/fd/$fd") || exit 3
      bytes=$(printf '%s\n' "$size" | awk '{ print $1 }') || exit 3
      echo "recovered-bytes=$bytes"
    fi
    ;;
  listen)
    port=$(field PORT)
    listing=$(lsof -nP -a -iTCP:"$port" -sTCP:LISTEN -F p) || exit 3
    found=$(printf '%s\n' "$listing" | awk '/^p/ { print substr($0, 2) }') || exit 3
    if [ "$found" = "$pid" ]; then
      echo "listener-found-by-port=yes"
    else
      echo "listener-found-by-port=no found=[$found]"
    fi
    listing=$(lsof -nP -a -p "$pid" -iTCP:"$port" -F n) || exit 3
    printf '%s\n' "$listing" | awk -v p="$port" '
      /^n/ { sub(":" p "$", "", $0); print "name=" substr($0, 2) ":PORT" }'
    listing=$(lsof -nP -p "$pid" -iTCP:"$port" -F f) || exit 3
    or=$(printf '%s\n' "$listing" | awk '/^f/ { c++ } END { print c + 0 }') || exit 3
    listing=$(lsof -nP -a -p "$pid" -iTCP:"$port" -F f) || exit 3
    and=$(printf '%s\n' "$listing" | awk '/^f/ { c++ } END { print c + 0 }') || exit 3
    echo "and-files=$and"
    if [ "$or" -gt "$and" ]; then
      echo "or-lists-more=yes"
    else
      echo "or-lists-more=no or=$or and=$and"
    fi
    ;;
  *)
    echo "unknown mode: $mode" >&2
    exit 2
    ;;
esac
