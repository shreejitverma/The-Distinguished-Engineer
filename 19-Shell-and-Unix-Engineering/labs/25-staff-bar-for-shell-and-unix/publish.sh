#!/bin/sh
# publish.sh METHOD DIR: a reader holds FILE open, a writer replaces it, then the reader reads.
# METHOD inplace truncates and rewrites the same inode; METHOD atomic writes a temporary file in
# the same directory and rename(2)s it over FILE (POSIX.1-2024 rename: new stays visible throughout).
# Prints what the already-open reader saw and whether the inode changed.
# Usage: publish.sh inplace|atomic DIR
method=${1-} dir=${2-}
[ -d "$dir" ] || {
  echo "usage: publish.sh inplace|atomic DIR" >&2
  exit 2
}
file=$dir/config
printf 'old-config-line\n' >"$file"
exec 3<"$file"
# shellcheck disable=SC2012,SC2312 # ls -i is the POSIX way to read an inode number; file was just created
before=$(ls -i "$file" | awk '{ print $1 }')
case $method in
  inplace)
    printf 'NEW\n' >"$file"
    ;;
  atomic)
    tmp=$(mktemp "$dir/config.XXXXXX") || exit 1
    printf 'NEW\n' >"$tmp" && mv -f "$tmp" "$file"
    ;;
  *)
    echo "usage: publish.sh inplace|atomic DIR" >&2
    exit 2
    ;;
esac
# shellcheck disable=SC2012,SC2312 # same reason as above
after=$(ls -i "$file" | awk '{ print $1 }')
seen=$(cat <&3)
exec 3<&-
if [ "$before" = "$after" ]; then changed=no; else changed=yes; fi
final=$(cat "$file")
printf 'reader-saw=%s inode-changed=%s final=%s\n' "$seen" "$changed" "$final"
