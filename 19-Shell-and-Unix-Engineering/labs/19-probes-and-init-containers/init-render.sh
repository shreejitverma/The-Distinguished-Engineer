#!/bin/sh
# init-render: an idempotent init-container step. Renders OUTDIR/app.conf through a temp file and a rename,
# so a reader (or a restarted init container) never sees a half-written config.
# Usage: init-render.sh OUTDIR HOST PORT [crash]
#   crash exits 70 after writing the temp file and before the rename, to model a kill at the worst moment.
# The temp name is fixed, not per-pid: init containers run one at a time, and a leftover from a killed run
# is overwritten instead of accumulating in the emptyDir.
set -eu

if [ "$#" -lt 3 ]; then
  echo "usage: init-render.sh OUTDIR HOST PORT [crash]" >&2
  exit 2
fi
outdir=$1
host=$2
port=$3
mode=${4-}
case $port in
  '' | *[!0-9]*)
    echo "init-render: port must be a number: $port" >&2
    exit 64
    ;;
  *) ;;
esac
tmp=$outdir/.app.conf.tmp
printf 'host=%s\nport=%s\n' "$host" "$port" >"$tmp"
if [ "$mode" = crash ]; then
  exit 70
fi
mv -f "$tmp" "$outdir/app.conf"
