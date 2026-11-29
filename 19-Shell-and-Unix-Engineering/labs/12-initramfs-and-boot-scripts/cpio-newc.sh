#!/bin/sh
# cpio-newc.sh MANIFEST [OUTPUT]
#
# Without OUTPUT the archive goes to standard output.
# Write an initramfs-style "newc" (070701) cpio archive from a manifest, the way the kernel's
# usr/gen_init_cpio does, using only the shell, printf, wc and cat.
# The format is documented in Documentation/driver-api/early-userspace/buffer-format.rst.
#
# Manifest lines (names must not contain whitespace; modes are octal):
#   dir   NAME MODE
#   file  NAME MODE SOURCE
#   slink NAME TARGET
# Blank lines and lines starting with # are ignored.
# Parents must appear before children: the kernel extractor never creates a missing directory.

set -eu

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  echo "usage: cpio-newc.sh MANIFEST [OUTPUT]" >&2
  exit 2
fi
if [ "$#" -eq 2 ]; then
  exec >"$2"
fi

# Offsets are tracked so that padding can be computed without ever holding a NUL in a variable.
off=0
ino=0

# oct2dec OCTAL: print the decimal value of an octal digit string (no bash or ksh 8# syntax).
oct2dec() {
  s=$1
  v=0
  while [ -n "$s" ]; do
    d=${s%"${s#?}"}
    s=${s#?}
    case $d in
      [0-7]) ;;
      *)
        echo "cpio-newc.sh: bad octal mode: $1" >&2
        exit 1
        ;;
    esac
    v=$((v * 8 + d))
  done
  echo "$v"
}

# pad: write NUL bytes until the running offset is a multiple of 4.
pad() {
  while [ $((off % 4)) -ne 0 ]; do
    printf '\000'
    off=$((off + 1))
  done
}

# entry NAME MODE NLINK SIZE: write one 110-byte header plus the NUL-terminated name, padded.
entry() {
  name=$1
  namesize=$((${#1} + 1))
  ino=$((ino + 1))
  # magic, ino, mode, uid, gid, nlink, mtime, filesize, maj, min, rmaj, rmin, namesize, chksum
  printf '070701%08X%08X%08X%08X%08X%08X%08X%08X%08X%08X%08X%08X%08X' \
    "$ino" "$2" 0 0 "$3" 0 "$4" 0 0 0 0 "$namesize" 0
  printf '%s\000' "$name"
  off=$((off + 110 + namesize))
  pad
}

while read -r kind name a b || [ -n "$kind" ]; do
  case $kind in
    "" | \#*) continue ;;
    dir)
      perm=$(oct2dec "$a")
      entry "$name" $((16384 + perm)) 2 0
      ;;
    file)
      size=$(wc -c <"$b")
      size=${size##* }
      perm=$(oct2dec "$a")
      entry "$name" $((32768 + perm)) 1 "$size"
      cat "$b"
      off=$((off + size))
      pad
      ;;
    slink)
      # The link target is the data of the entry, with no terminating NUL.
      size=${#a}
      entry "$name" $((40960 + 511)) 1 "$size"
      printf '%s' "$a"
      off=$((off + size))
      pad
      ;;
    *)
      echo "cpio-newc.sh: unknown entry kind: $kind" >&2
      exit 1
      ;;
  esac
done <"$1"

# End-of-archive marker; the kernel resets its hard-link table when it sees it.
entry TRAILER!!! 0 1 0
