#!/bin/sh
# fd-offset.sh DIR: the file offset belongs to the open file description, which a child shares.
# A child (dd) reads 5 bytes through descriptor 3, then lsof reports the offset of this shell's fd 3.
set -eu
dir=$(cd "$1" && pwd -P)
printf 'hello world\n' >"$dir/in"
exec 3<"$dir/in"
dd bs=1 count=5 <&3 >/dev/null 2>&1
off=$(lsof -o -a -p "$$" -d 3 -F fo | awk '/^o/ { print substr($0, 2) }')
printf 'lsof-offset=%s\n' "${off:-none}"
rest=$(cat <&3)
printf 'rest=[%s]\n' "$rest"
