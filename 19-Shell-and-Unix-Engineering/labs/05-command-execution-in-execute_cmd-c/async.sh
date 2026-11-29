#!/bin/sh
# Start the probe as an asynchronous command and wait for it.
# Usage: async.sh PROBE
"$1" &
wait "$!"
