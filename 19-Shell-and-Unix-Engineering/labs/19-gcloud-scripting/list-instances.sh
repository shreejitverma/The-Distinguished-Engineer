#!/bin/sh
# list-instances.sh [sentinel|naive]: print "NAME IP ZONE" for every instance, then "count=N".
# sentinel (default) asks gcloud for a "-" where an instance has no external IP, so every row has
# three tab-separated fields. naive leaves the field empty, and the shell's read then merges the
# two adjacent tabs (POSIX.1-2024 XCU 2.6.5: a tab in IFS is IFS white space), shifting the zone
# into the IP column.
set -eu
case $0 in
  */*) here=${0%/*} ;;
  *) here=. ;;
esac
# shellcheck source-path=SCRIPTDIR source=gc-lib.sh
. "$here/gc-lib.sh"
mode=${1-sentinel}
case $mode in
  sentinel) fmt='value(name,networkInterfaces[0].accessConfigs[0].natIP.basename(undefined=-),zone.basename())' ;;
  naive) fmt='value(name,networkInterfaces[0].accessConfigs[0].natIP,zone.basename())' ;;
  *)
    printf 'usage: %s [sentinel|naive]\n' "$0" >&2
    exit 64
    ;;
esac
tab=$(printf '\t')
# Capture first: a failing gcloud must stop the script, which a pipeline into the loop would hide.
rows=$(gcloud compute instances list --format="$fmt") || exit
count=0
while IFS=$tab read -r name ip zone; do
  [ -n "$name" ] || continue
  printf '%s %s %s\n' "$name" "$ip" "$zone"
  count=$((count + 1))
done <<EOF2
$rows
EOF2
printf 'count=%d\n' "$count"
