#!/bin/sh
# probe-ln: show what ln does when the destination is a symlink to a directory.
# Usage: probe-ln.sh DIR   (DIR must exist and be empty; the probe creates files only inside it)
set -eu
cd "$1"
mkdir real
ln -s real current
: >gen2
ln -sf "$PWD/gen2" current
if [ -e real/gen2 ]; then
  echo "ln -sf: created real/gen2"
else
  echo "ln -sf: did not create real/gen2"
fi
t=$(readlink current)
echo "after ln -sf: current -> ${t##*/}"
ln -sfn "$PWD/gen2" current
t=$(readlink current)
echo "after ln -sfn: current -> ${t##*/}"
