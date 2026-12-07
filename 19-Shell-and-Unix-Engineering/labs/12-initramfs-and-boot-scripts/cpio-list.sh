#!/bin/sh
# cpio-list.sh ARCHIVE
#
# List an initramfs buffer the way the kernel's unpacker walks it (init/initramfs.c,
# unpack_to_rootfs): a sequence of "newc" members, NUL padding between members, a TRAILER!!!
# entry that ends one archive, and further archives concatenated after it.
# A gzip segment is decompressed and listed too; it must be the last segment (a real kernel
# learns where a compressed segment ends from the decompressor, which this script cannot).
#
# Output, one line per member: TYPE OCTAL-PERMISSIONS SIZE NAME [-> TARGET]
# where TYPE is d (directory), f (regular file), l (symlink) or ? (anything else).
# Segment markers: "== cpio at OFFSET" before the first member of each archive, "== trailer at
# OFFSET" for its end-of-archive entry, and "== gzip at OFFSET" before a compressed segment.
# Errors use the kernel's own wording and exit 1.

set -u

if [ "$#" -ne 1 ]; then
  echo "usage: cpio-list.sh ARCHIVE" >&2
  exit 2
fi

work=$(mktemp -d) || exit 1
trap 'rm -rf "$work"' EXIT

# bytes FILE OFFSET COUNT: print COUNT bytes of FILE starting at 0-based OFFSET.
bytes() {
  dd if="$1" bs=1 skip="$2" count="$3" 2>/dev/null
}

# hexbyte FILE OFFSET: print the byte at OFFSET as two lowercase hex digits.
hexbyte() {
  bytes "$1" "$2" 1 >"$work/byte" || return 1
  dumped=$(od -An -v -tx1 "$work/byte") || return 1
  # BSD od pads both sides of the byte. read strips that padding without field splitting.
  IFS=' ' read -r byte <<EOF
$dumped
EOF
  printf '%s\n' "$byte"
}

fail() {
  echo "cpio-list.sh: $1 at offset $2" >&2
  exit 1
}

# walk FILE: list every segment of FILE; recurses into a gzip segment.
walk() {
  file=$1
  total=$(wc -c <"$file") || return 1
  total=${total##* }
  off=0
  inarchive=0
  while [ "$off" -lt "$total" ]; do
    first=$(hexbyte "$file" "$off") || return 1
    if [ "$first" = 30 ] && [ $((off % 4)) -eq 0 ]; then
      magic=$(bytes "$file" "$off" 6) || return 1
      case $magic in
        070701 | 070702) ;;
        070707) fail "incorrect cpio method used: use -H newc option" "$off" ;;
        *) fail "no cpio magic" "$off" ;;
      esac
      if [ "$inarchive" -eq 0 ]; then
        echo "== cpio at $off"
        inarchive=1
      fi
      # member runs in a command substitution, so its failure must be passed on explicitly
      result=$(member "$file" "$off") || exit 1
      off=${result%% *}
      if [ "$result" != "$off" ]; then
        inarchive=0
      fi
    elif [ "$first" = 00 ]; then
      off=$((off + 1))
    elif [ "$first" = 1f ] && second=$(hexbyte "$file" $((off + 1))) && [ "$second" = 8b ]; then
      echo "== gzip at $off"
      tail -c "+$((off + 1))" "$file" >"$work/gzip.$off" || return 1
      gzip -dc "$work/gzip.$off" >"$work/seg.$off" || return 1
      walk "$work/seg.$off"
      return
    else
      fail "invalid magic at start of compressed archive" "$off"
    fi
  done
}

# member FILE OFFSET: list the member whose header starts at OFFSET (listing lines go to fd 3,
# the terminal) and print "NEXT-OFFSET" on stdout, or "NEXT-OFFSET trailer" for TRAILER!!!.
member() {
  file=$1
  at=$2
  hdr=$(bytes "$file" "$at" 110) || fail "cannot read header" "$at"
  if [ "${#hdr}" -ne 110 ]; then
    fail "truncated header" "$at"
  fi
  rest=${hdr#??????}
  i=1
  while [ "$i" -le 13 ]; do
    f=${rest%"${rest#????????}"}
    rest=${rest#????????}
    case $f in
      *[!0123456789abcdefABCDEF]*) fail "damaged header" "$at" ;;
      *) ;;
    esac
    case $i in
      2) mode=$((0x$f)) ;;
      7) size=$((0x$f)) ;;
      12) namesize=$((0x$f)) ;;
      *) ;;
    esac
    i=$((i + 1))
  done
  name=$(bytes "$file" $((at + 110)) $((namesize - 1))) || fail "cannot read name" "$at"
  data=$(((at + 110 + namesize + 3) / 4 * 4))
  next=$(((data + size + 3) / 4 * 4))
  if [ "$name" = "TRAILER!!!" ]; then
    echo "== trailer at $at" >&3
    echo "$next trailer"
    return 0
  fi
  case $((mode & 61440)) in
    16384) type=d ;;
    32768) type=f ;;
    40960) type=l ;;
    *) type='?' ;;
  esac
  line=$(printf '%s %o %s %s' "$type" $((mode & 4095)) "$size" "$name")
  if [ "$type" = l ]; then
    target=$(bytes "$file" "$data" "$size") || fail "cannot read symlink target" "$at"
    line="$line -> $target"
  fi
  echo "$line" >&3
  echo "$next"
}

exec 3>&1
walk "$1"
