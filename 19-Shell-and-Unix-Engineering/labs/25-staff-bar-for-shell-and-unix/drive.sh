#!/bin/sh
# drive.sh MODE WORKDIR: start cleanup.sh under $LAB_SHELL, TERM it once its child exists, report.
# Usage: drive.sh foreground|wait WORKDIR
mode=${1-} work=${2-}
here=${0%/*}
: >"$work/child.pid"
# shellcheck disable=SC2086 # LAB_SHELL is a command plus optional arguments, split on purpose
${LAB_SHELL:-sh} "$here/cleanup.sh" "$mode" "$work" &
script=$!
i=0
while [ ! -s "$work/child.pid" ] && [ "$i" -lt 100 ]; do
  /bin/sleep 0.1
  i=$((i + 1))
done
if [ ! -s "$work/child.pid" ]; then
  kill "$script" 2>/dev/null
  echo "child never started" >&2
  exit 1
fi
kill -TERM "$script"
wait "$script"
rc=$?
if [ "$mode" = wait ]; then
  child=$(cat "$work/child.pid")
  kill "$child" 2>/dev/null
fi
saw=$(cat "$work/log")
printf 'trap-saw=%s status=%s\n' "$saw" "$rc"
