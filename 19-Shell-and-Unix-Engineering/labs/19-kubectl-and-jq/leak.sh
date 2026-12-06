#!/bin/sh
# leak.sh MODE: start a jq that holds a secret-shaped value and report whether the process list shows it.
#   arg      the value is passed as --arg s VALUE            (lands in jq's argv)
#   rawfile  the value is passed as --rawfile s FILE         (argv holds only the file name)
# jq blocks reading a FIFO whose read-write end this script holds, so it stays alive while ps runs.
# jq is released by writing one JSON value, not by closing the FIFO: `input` returns after one value.
# Waiting for end of file instead hangs under yash 2.58.1 (Alpine), where the background job's
# parent still holds a write end of the FIFO, so jq never sees end of file.
# Prints "visible" or "hidden"; exits 2 if the jq process never appeared in the process list.
# The value is assembled at run time so this file's own text and argv never contain it.
mode=${1:?usage: leak.sh arg|rawfile}
scratch=$(mktemp -d "${LAB_TMP:?LAB_TMP must name a scratch directory}/leak.XXXXXX") || exit 2
trap 'exec 3>&-; rm -rf "$scratch"' EXIT
value=$(printf '%s%s' 'secre' 't-EXAMPLE-NOT-A-REAL-KEY')
printf '%s' "$value" >"$scratch/value"
mkfifo "$scratch/in" || exit 2
exec 3<>"$scratch/in"
case $mode in
  arg)
    jq -n --arg s "$value" 'input' <"$scratch/in" 3>&- >/dev/null 2>&1 &
    ;;
  rawfile)
    jq -n --rawfile s "$scratch/value" 'input' <"$scratch/in" 3>&- >/dev/null 2>&1 &
    ;;
  *)
    printf 'unknown mode %s\n' "$mode" >&2
    exit 64
    ;;
esac
pid=$!
verdict=''
tries=0
while [ "$tries" -lt 10 ] && [ -z "$verdict" ]; do
  /bin/sleep 1
  tries=$((tries + 1))
  listing=$(ps -A -o args= 2>/dev/null || ps -o args= 2>/dev/null)
  case $listing in
    *"jq -n --$mode s "*)
      case $listing in
        *"$value"*) verdict=visible ;;
        *) verdict=hidden ;;
      esac
      ;;
    *) ;;
  esac
done
printf '0\n' >&3
exec 3>&-
wait "$pid"
if [ -z "$verdict" ]; then
  printf 'jq never appeared in the process list\n' >&2
  exit 2
fi
printf '%s\n' "$verdict"
