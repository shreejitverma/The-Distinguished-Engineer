#!/bin/sh
# Probe for the non-POSIX `wait -n`: it returns when the first of several jobs finishes.
# One job has already exited with status 4 and one is still sleeping.
# Where `wait -n` is rejected, the shell may exit; the EXIT trap still kills the sleeper.
exec 2>/dev/null

/bin/sh -c 'exit 4' &
/bin/sleep 3 &
slow=$!
trap 'kill "$slow"' EXIT
/bin/sleep 1
# shellcheck disable=SC3045 # wait -n is the probe
wait -n
st=$?
if kill -0 "$slow"; then
  alive=alive
else
  alive=dead
fi
echo "status=$st"
echo "slow=$alive"
