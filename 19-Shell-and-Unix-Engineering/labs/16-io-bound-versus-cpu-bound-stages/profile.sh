#!/bin/sh
# profile.sh MODE DIR [N]: run a synthetic pipeline with every stage wrapped in `iotool timed`,
# write DIR/stages.log, and print classify.sh's table.  IOTOOL must name the built binary.
#   cpu        gen | filter (100 ms CPU per 64 KiB block, 8 blocks) | cat   -> the filter is the bottleneck
#   io         gen | filter (125 ms sleep per block, no CPU)        | cat   -> nothing is busy
#   balanced   gen | filter (100 ms CPU) | filter (100 ms CPU) | cat          -> two CPU stages overlap
#   fanout-cpu N independent 500 ms CPU jobs started with & and joined with wait
#   fanout-io  N independent 1 s sleeps started with & and joined with wait
#   early-exit endless gen | dd bs=1 count=1: the reader leaves, the producer must stop
# DIR must exist; the log is truncated, nothing is removed.
set -eu
mode=${1:?usage: profile.sh MODE DIR [N]}
dir=${2:?usage: profile.sh MODE DIR [N]}
n=${3:-4}
t=${IOTOOL:?profile.sh: set IOTOOL to the iotool binary}
here=$(cd "$(dirname "$0")" && pwd)
test -d "$dir" || {
  echo "profile.sh: $dir is not a directory" >&2
  exit 2
}
STAGETIME_LOG=$dir/stages.log
export STAGETIME_LOG
: >"$STAGETIME_LOG"
block=65536
total=$((8 * block))

case $mode in
  cpu)
    "$t" timed gen "$t" gen "$total" "$block" | "$t" timed filter "$t" filter 100 0 "$block" | "$t" timed sink cat >/dev/null
    ;;
  io)
    "$t" timed gen "$t" gen "$total" "$block" | "$t" timed filter "$t" filter 0 125 "$block" | "$t" timed sink cat >/dev/null
    ;;
  balanced)
    "$t" timed gen "$t" gen "$total" "$block" | "$t" timed filter1 "$t" filter 100 0 "$block" \
      | "$t" timed filter2 "$t" filter 100 0 "$block" | "$t" timed sink cat >/dev/null
    ;;
  fanout-cpu)
    i=0
    while [ "$i" -lt "$n" ]; do
      i=$((i + 1))
      "$t" timed "job$i" "$t" burn 500 &
    done
    wait
    ;;
  fanout-io)
    i=0
    while [ "$i" -lt "$n" ]; do
      i=$((i + 1))
      "$t" timed "job$i" /bin/sleep 1 &
    done
    wait
    ;;
  early-exit)
    "$t" timed gen "$t" gen 0 "$block" | dd bs=1 count=1 of=/dev/null 2>/dev/null
    ;;
  *)
    echo "profile.sh: unknown mode '$mode'" >&2
    exit 2
    ;;
esac
"$here/classify.sh" "$STAGETIME_LOG"
