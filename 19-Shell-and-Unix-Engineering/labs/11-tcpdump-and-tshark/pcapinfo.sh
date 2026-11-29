#!/bin/sh
# pcapinfo.sh FILE
# Decode a classic pcap savefile by hand with od and shell arithmetic, the way pcap-savefile(5)
# describes it: the magic number fixes the byte order and the time stamp resolution, then a 24-byte
# file header and a 16-byte header before every packet. Prints one summary line, one line per
# packet, and a total line. Exit status 2 for a file that is not a classic pcap file, 3 for a
# truncated one.
set -eu

file=${1:?usage: pcapinfo.sh FILE}

# one decimal byte per positional parameter; native zsh splits a command substitution but not a
# variable, so the substitution stays inline. An od failure leaves no bytes, which the length check below reports.
# shellcheck disable=SC2046,SC2248,SC2312 # splitting od output into one word per byte is the point
set -- $(od -An -v -tu1 "$file" 2>/dev/null)

if [ "$#" -lt 24 ]; then
  echo "pcapinfo: $file is shorter than the 24-byte file header" >&2
  exit 3
fi

magic=$(printf '%02x%02x%02x%02x' "$1" "$2" "$3" "$4")
case $magic in
  d4c3b2a1) order=little res=micro ;;
  a1b2c3d4) order=big res=micro ;;
  4d3cb2a1) order=little res=nano ;;
  a1b23c4d) order=big res=nano ;;
  *)
    echo "pcapinfo: $file is not a classic pcap file (first four bytes $magic)" >&2
    exit 2
    ;;
esac

# u16 B0 B1 and u32 B0 B1 B2 B3 set v from bytes in file order, honoring the file's byte order
u16() {
  if [ "$order" = little ]; then v=$(($1 + $2 * 256)); else v=$(($2 + $1 * 256)); fi
}
u32() {
  if [ "$order" = little ]; then
    v=$(($1 + $2 * 256 + $3 * 65536 + $4 * 16777216))
  else
    v=$(($4 + $3 * 256 + $2 * 65536 + $1 * 16777216))
  fi
}

u16 "$5" "$6"
major=$v
u16 "$7" "$8"
minor=$v
u32 "${17}" "${18}" "${19}" "${20}"
snaplen=$v
u32 "${21}" "${22}" "${23}" "${24}"
linktype=$((v & 65535))
echo "magic=$magic order=$order resolution=$res version=$major.$minor snaplen=$snaplen linktype=$linktype"
shift 24

if [ "$res" = micro ]; then fracfmt='%06d'; else fracfmt='%09d'; fi
n=0 captured=0 original=0
while [ "$#" -ge 16 ]; do
  u32 "$1" "$2" "$3" "$4"
  sec=$v
  u32 "$5" "$6" "$7" "$8"
  frac=$v
  u32 "$9" "${10}" "${11}" "${12}"
  cap=$v
  u32 "${13}" "${14}" "${15}" "${16}"
  len=$v
  if [ "$#" -lt $((16 + cap)) ]; then
    echo "pcapinfo: packet $((n + 1)) claims $cap bytes but the file ends first" >&2
    exit 3
  fi
  etype=none
  if [ "$cap" -ge 14 ]; then etype=$(printf '%02x%02x' "${29}" "${30}"); fi
  n=$((n + 1))
  captured=$((captured + cap))
  original=$((original + len))
  # shellcheck disable=SC2059 # fracfmt is one of the two constants chosen above
  printf "%d ts=%d.$fracfmt caplen=%d len=%d ethertype=%s\n" "$n" "$sec" "$frac" "$cap" "$len" "$etype"
  shift $((16 + cap))
done
if [ "$#" -ne 0 ]; then
  echo "pcapinfo: $# trailing bytes after the last packet" >&2
  exit 3
fi
echo "packets=$n caplen_total=$captured len_total=$original"
