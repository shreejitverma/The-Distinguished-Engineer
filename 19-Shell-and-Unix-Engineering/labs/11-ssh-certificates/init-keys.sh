#!/bin/sh
# init-keys.sh DIR NAME... - create DIR and an unencrypted ed25519 key pair DIR/NAME and DIR/NAME.pub
# for each NAME. Refuses to overwrite: an existing DIR/NAME is an error, so a typo cannot clobber a key.
set -eu

if [ "$#" -lt 2 ]; then
  echo "usage: init-keys.sh DIR NAME..." >&2
  exit 2
fi
dir=$1
shift
mkdir -p "$dir"
for name in "$@"; do
  if [ -e "$dir/$name" ]; then
    echo "init-keys: $dir/$name exists" >&2
    exit 1
  fi
  ssh-keygen -q -t ed25519 -N '' -C "lab-$name" -f "$dir/$name"
done
