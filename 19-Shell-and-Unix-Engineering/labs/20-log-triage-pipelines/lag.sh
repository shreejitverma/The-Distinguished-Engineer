#!/bin/sh
# lag.sh plain|fflush AWK [AWKARG...]: print how many whole seconds pass before the first line that
# AWK printed reaches the end of a pipeline, when the producer writes one line and then stays alive for 3 s.
# A stage that block-buffers its output delivers the line only when the producer closes the pipe
# (3 s or more); a stage that flushes delivers it at once (0 or 1 s on a stalled machine).
set -eu

mode=${1-}
[ "$#" -ge 2 ] || {
  printf 'usage: lag.sh plain|fflush AWK [AWKARG...]\n' >&2
  exit 2
}
shift
case $mode in
  plain) prog='{ print }' ;;
  fflush) prog='{ print; fflush() }' ;;
  *)
    printf 'lag.sh: unknown mode %s\n' "$mode" >&2
    exit 2
    ;;
esac

start=$(date +%s)
end=$({
  printf 'a\n'
  /bin/sleep 3
} | "$@" "$prog" | {
  read -r _
  date +%s
})
echo $((end - start))
