#!/bin/sh
# progress: report UPDATES progress updates on stderr the way real tools do, then print "done" on stdout.
# Usage: progress.sh [--force-cr | --force-lines] [UPDATES]
# Default mode: carriage-return rewriting when stderr is a terminal, one line per 10 percent otherwise.
# --force-cr shows what a capture sees when a tool rewrites its meter without checking for a terminal.
mode=auto
case ${1-} in
  --force-cr)
    mode=cr
    shift
    ;;
  --force-lines)
    mode=lines
    shift
    ;;
  *) ;;
esac
n=${1-100}
case $n in
  '' | *[!0-9]* | 0)
    printf 'progress: error: UPDATES must be a positive integer\n' >&2
    exit 2
    ;;
  *) ;;
esac
if [ "$mode" = auto ]; then
  if [ -t 2 ]; then
    mode=cr
  else
    mode=lines
  fi
fi
i=0
last=0
while [ "$i" -lt "$n" ]; do
  i=$((i + 1))
  pct=$((i * 100 / n))
  if [ "$mode" = cr ]; then
    printf '\r%3d%%' "$pct" >&2
  elif [ $((pct % 10)) -eq 0 ] && [ "$pct" -ne "$last" ]; then
    printf 'progress: %d%%\n' "$pct" >&2
    last=$pct
  fi
done
if [ "$mode" = cr ]; then
  printf '\n' >&2
fi
printf 'done\n'
