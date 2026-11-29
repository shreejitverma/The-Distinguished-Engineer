#!/bin/sh
# pipe-source.sh MODE: source a file from a while-read loop and print X afterwards.
#   pipe      printf LIST | while read -r f; do . "$f"; done
#   redirect  while read -r f; do . "$f"; done <LIST
# POSIX leaves open whether the last stage of a pipeline runs in the current shell (XCU 2.13).
# Scratch files go under DRIVE_TMP (default TMPDIR, then /tmp), in a fresh mktemp -d directory.
dir=$(mktemp -d "${DRIVE_TMP:-${TMPDIR:-/tmp}}/pipe-source.XXXXXX") || exit 70
printf 'X=sourced\n' >"$dir/init.env"
printf '%s\n' "$dir/init.env" >"$dir/list"
X=orig
case $1 in
  pipe)
    printf '%s\n' "$dir/init.env" | while read -r f; do
      # shellcheck disable=SC1090 # the file is chosen at run time
      . "$f"
    done
    ;;
  redirect)
    while read -r f; do
      # shellcheck disable=SC1090 # the file is chosen at run time
      . "$f"
    done <"$dir/list"
    ;;
  *)
    echo "usage: pipe-source.sh pipe|redirect" >&2
    exit 64
    ;;
esac
printf 'X=%s\n' "$X"
