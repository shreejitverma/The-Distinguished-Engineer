#!/bin/sh
# holders.sh FILE: who has FILE open?
# Starts a reader in the background, finds it with lsof -t, and prints the exit status lsof
# returns while FILE is held and after the reader has exited.
file=$1
gate=$file.gate
mkfifo "$gate" || exit 1
job=
cleanup() {
  if [ -n "$job" ]; then
    kill -KILL "$job" 2>/dev/null || :
    { wait "$job" || :; } 2>/dev/null
  fi
  rm -f "$gate"
}
trap cleanup EXIT
(
  exec 3<"$file"
  # Block until the parent ends the holder after its last query.
  read -r _ <"$gate"
) &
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
cleanup
job=
lsof -t -- "$file" >/dev/null 2>&1
echo "status-after-release=$?"
