#!/bin/sh
# probe-readlink: report whether readlink -z (NUL-terminated output) exists in this readlink.
# Usage: probe-readlink.sh DIR   (DIR must exist and be empty; the probe creates files only inside it)
set -eu
cd "$1"
ln -s target l
case $(readlink --version 2>&1) in
  *coreutils*) flavor=coreutils ;;
  *) flavor=other ;;
esac
if bytes=$(readlink -z l 2>/dev/null | wc -c); then
  bytes=$(printf '%s' "$bytes" | tr -d ' ')
else
  bytes=0
fi
if [ "$bytes" -gt 0 ]; then
  echo "flavor=$flavor z=ok bytes=$bytes"
else
  echo "flavor=$flavor z=rejected"
fi
