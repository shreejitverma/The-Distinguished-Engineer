#!/bin/sh
# Probes for how a shell delivers SIGCHLD to a trap.
# Usage: sigchld-trap.sh count|early
# Diagnostics go to /dev/null; each probe prints key=value lines on standard output only.
exec 2>/dev/null

mode=${1:?usage: sigchld-trap.sh count|early}

case $mode in
  count)
    # Five children exit within milliseconds of each other while the shell is blocked in a
    # foreground /bin/sleep 2, so no trap can run between them.
    # The sleep itself is a sixth child.
    n=0
    trap 'n=$((n + 1))' CHLD
    i=0
    while [ "$i" -lt 5 ]; do
      /bin/sh -c '/bin/sleep 1; exit 0' &
      i=$((i + 1))
    done
    /bin/sleep 2
    echo "traps=$n"
    trap - CHLD
    wait
    ;;
  early)
    # A trapped signal must make wait return at once with a status above 128 (POSIX.1-2024
    # XCU 2.12), but SIGCHLD is special in several shells.
    n=0
    trap 'n=$((n + 1))' CHLD
    /bin/sleep 2 &
    long=$!
    /bin/sh -c 'exit 0' &
    wait "$long"
    st=$?
    if kill -0 "$long"; then
      alive=alive
    else
      alive=dead
    fi
    echo "status=$st"
    echo "long=$alive"
    echo "traps=$n"
    trap - CHLD
    kill "$long"
    wait
    ;;
  *)
    echo "sigchld-trap.sh: unknown mode: $mode"
    exit 64
    ;;
esac
