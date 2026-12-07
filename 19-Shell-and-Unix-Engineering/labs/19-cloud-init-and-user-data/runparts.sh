#!/bin/sh
# runparts: a model of cloudinit.subp.runparts(), which cloud-init's scripts_user module uses
# to run every file in /var/lib/cloud/instance/scripts (cloud-init 26.2 cloudinit/subp.py).
# Each executable regular file is run in name order by a direct execve (no shell fallback);
# a failure does not stop the next file; after the last file, one summary error.
# Usage: runparts.sh EXEC DIR
#   EXEC  a program that execve()s its first argument (execprobe, built from execprobe.c)
#   DIR   the directory to run; a missing DIR is skipped (skip_no_exist=True)
set -u

if [ "$#" -ne 2 ]; then
  echo "usage: $0 EXEC DIR" >&2
  exit 2
fi
exec_prog=$1
dir=$2
[ -d "$dir" ] || exit 0

failed=
nfailed=0
attempted=0
# sorted(os.listdir()) is code point order and includes dot files: ls -A in the C locale.
# macOS /bin/ls colors a non-tty when CLICOLOR_FORCE is set, so the bytes are not the filename.
# Native zsh does not split an unquoted expansion, so the names are read one per line.
# A pipeline would run this loop in a subshell in other shells and drop nfailed.
list=$(mktemp) || exit 2
trap 'rm -f "$list"' EXIT
{
  unset CLICOLOR CLICOLOR_FORCE
  LC_ALL=C ls -A "$dir"
} >"$list"
while IFS= read -r name <&3; do
  [ -n "$name" ] || continue
  file=$dir/$name
  if [ -f "$file" ] && [ -x "$file" ]; then
    attempted=$((attempted + 1))
    # Close the listing fd so a script does not inherit it.
    "$exec_prog" "$file" 3<&-
    rc=$?
    if [ "$rc" -ne 0 ]; then
      failed=${failed:+$failed,}$name
      nfailed=$((nfailed + 1))
    fi
  elif [ -f "$file" ]; then
    echo "skipping $file as its not executable or the underlying file system is mounted without executable permissions." >&2
  else
    : # a directory or special file: cloud-init logs this at debug level only
  fi
done 3<"$list"
rm -f "$list"

if [ "$nfailed" -gt 0 ] && [ "$attempted" -gt 0 ]; then
  echo "Runparts: $nfailed failures ($failed) in $attempted attempted commands" >&2
  exit 1
fi
