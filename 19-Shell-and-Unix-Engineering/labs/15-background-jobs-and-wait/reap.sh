#!/bin/sh
# reap.sh NAME:SECONDS:STATUS...: start every task in the background, then collect every exit status.
# A task is `"$VICTIM" after SECONDS STATUS`: it sleeps, then exits with STATUS.
# All tasks run at once; statuses are collected with `wait PID` in launch order, so a task that
# finished early is still reported correctly, and the bare `wait` (which discards statuses in some
# shells) is never used.
# Exit status: 0 if every task exited 0, 1 if any task failed, 2 for a usage error.
# Example: VICTIM=./bgvictim ./reap.sh a:3:0 b:0:3 c:3:9
#   a status=0
#   b status=3
#   c status=9
#   summary: 3 tasks, 2 failed
if [ "$#" -eq 0 ] || [ -z "${VICTIM-}" ]; then
  printf 'usage: VICTIM=PATH reap.sh NAME:SECONDS:STATUS...\n' >&2
  exit 2
fi

for spec in "$@"; do
  rest=${spec#*:}
  secs=${rest%%:*}
  code=${rest#*:}
  case $spec in
    ?*:*:*) ;;
    *)
      printf 'reap.sh: bad task %s\n' "$spec" >&2
      exit 2
      ;;
  esac
  case $secs:$code in
    :* | *: | *[!0-9:]* | *:*:*)
      printf 'reap.sh: bad task %s\n' "$spec" >&2
      exit 2
      ;;
    *) ;;
  esac
done

pids=
for spec in "$@"; do
  rest=${spec#*:}
  secs=${rest%%:*}
  code=${rest#*:}
  "$VICTIM" after "$secs" "$code" &
  pids="$pids $!"
done

failed=0
total=0
for spec in "$@"; do
  pids=${pids# }
  pid=${pids%% *}
  pids=${pids#"$pid"}
  wait "$pid"
  rc=$?
  printf '%s status=%s\n' "${spec%%:*}" "$rc"
  total=$((total + 1))
  if [ "$rc" -ne 0 ]; then
    failed=$((failed + 1))
  fi
done
printf 'summary: %s tasks, %s failed\n' "$total" "$failed"
[ "$failed" -eq 0 ]
