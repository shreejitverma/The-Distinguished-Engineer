#!/bin/sh
# spawn_loop.sh: run the external command CMD once per iteration, N times (one fork and exec each).
# Usage: spawn_loop.sh CMD N
cmd=${1:?usage: spawn_loop.sh CMD N}
n=${2:?usage: spawn_loop.sh CMD N}
i=0
while [ "$i" -lt "$n" ]; do
  "$cmd"
  i=$((i + 1))
done
