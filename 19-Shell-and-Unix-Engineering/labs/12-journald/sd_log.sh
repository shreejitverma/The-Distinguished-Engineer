#!/bin/sh
# Write a message to stdout in the form a journald stream understands: every physical line gets
# its own "<N>" prefix, because journald splits the stream at newlines and a prefix applies to
# one line only.
# usage: sd_log.sh LEVEL MESSAGE...   LEVEL is emerg|alert|crit|err|warning|notice|info|debug or 0..7
if [ "$#" -lt 2 ]; then
  printf 'usage: sd_log.sh LEVEL MESSAGE...\n' >&2
  exit 2
fi
level=$1
shift
case $level in
  emerg) n=0 ;;
  alert) n=1 ;;
  crit) n=2 ;;
  err) n=3 ;;
  warning) n=4 ;;
  notice) n=5 ;;
  info) n=6 ;;
  debug) n=7 ;;
  [0-7]) n=$level ;;
  *)
    printf 'sd_log.sh: unknown level: %s\n' "$level" >&2
    exit 2
    ;;
esac
IFS=' '
msg=$*
printf '%s\n' "$msg" | while IFS= read -r line; do
  printf '<%s>%s\n' "$n" "$line"
done
