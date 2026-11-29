#!/bin/sh
# holders.sh FILE: who has FILE open?
# Starts a reader in the background, finds it with lsof -t, and prints the exit status lsof
# returns while FILE is held and after the reader has exited.
file=$1
# shellcheck disable=SC2217 # sleep never reads stdin; the redirection only makes it hold the file
/bin/sleep 5 <"$file" &
job=$!
tries=0
pids=
while [ "$tries" -lt 100 ]; do
  if pids=$(lsof -t -- "$file" 2>/dev/null); then
    break
  fi
  tries=$((tries + 1))
  /bin/sleep 0.1
done
if [ "$pids" = "$job" ]; then
  echo "holder-is-job=yes"
else
  echo "holder-is-job=no pids=[$pids] job=$job"
fi
lsof -t -- "$file" >/dev/null 2>&1
echo "status-while-held=$?"
wait "$job"
lsof -t -- "$file" >/dev/null 2>&1
echo "status-after-release=$?"
