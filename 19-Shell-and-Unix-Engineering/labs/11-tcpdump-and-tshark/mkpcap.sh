#!/bin/sh
# shellcheck disable=SC2312 # every helper is pure printf, cut and arithmetic; a helper that failed would change the file size or bytes, which the lab tests pin exactly
# mkpcap.sh OUTFILE [SNAPLEN]
# Build a deterministic classic pcap file (Ethernet, microsecond time stamps) from hand-assembled
# frames, using only shell arithmetic, printf and cut, so a lab can run tcpdump and tshark offline
# with no privileges and no live capture. The file header is little-endian (magic bytes d4 c3 b2 a1).
# With SNAPLEN, each frame is cut to that many bytes and the original length is kept, exactly
# what a capture taken with -s SNAPLEN would store.
# The ten frames, in order: ARP request, IPv4 TCP SYN, SYN-ACK, ACK, PSH-ACK with an HTTP request,
# DNS query over UDP, ICMP echo, IPv6 TCP SYN, 802.1Q tagged IPv4 TCP SYN, IPv4 TCP SYN to port 8080
# whose TCP checksum is zero (what a transmit-offloaded packet looks like at the capture point).
set -eu

out=${1:?usage: mkpcap.sh OUTFILE [SNAPLEN]}
snaplen=${2:-262144}

# --- hex helpers: each prints hex digits with no separators ---

hexbyte() { printf '%02x' "$(($1 & 255))"; }
be16() { printf '%04x' "$(($1 & 65535))"; }
be32() { printf '%04x%04x' "$((($1 >> 16) & 65535))" "$(($1 & 65535))"; }
le32() { printf '%02x%02x%02x%02x' "$(($1 & 255))" "$((($1 >> 8) & 255))" "$((($1 >> 16) & 255))" "$((($1 >> 24) & 255))"; }

# hexlen HEX: the number of bytes in a hex string.
hexlen() {
  _hl=$1
  echo "$((${#_hl} / 2))"
}

# csum HEX: the 16-bit ones-complement Internet checksum (RFC 1071) of a hex string.
csum() {
  _cs=$1
  _sum=0
  case $((${#_cs} % 4)) in 0) ;; *) _cs=${_cs}00 ;; esac
  while [ -n "$_cs" ]; do
    _rest=${_cs#????}
    _w=${_cs%"$_rest"}
    _sum=$((_sum + 0x$_w))
    _cs=$_rest
  done
  while [ "$_sum" -gt 65535 ]; do
    _sum=$(((_sum & 65535) + (_sum >> 16)))
  done
  be16 "$((65535 - _sum))"
}

# splice HEX CHAR_OFFSET NEW4: replace the four hex digits at CHAR_OFFSET (0-based) of HEX.
splice() {
  printf '%s%s%s' "$(printf '%s' "$1" | cut -c"1-$2")" "$3" "$(printf '%s' "$1" | cut -c"$(($2 + 5))-")"
}

# hex2bin HEX: write the bytes a hex string names, with printf octal escapes.
hex2bin() {
  _hb=$1
  _fmt=
  while [ -n "$_hb" ]; do
    _rest=${_hb#??}
    _n=$((0x${_hb%"$_rest"}))
    _fmt="$_fmt\\$((_n / 64))$((_n / 8 % 8))$((_n % 8))"
    _hb=$_rest
  done
  # shellcheck disable=SC2059 # the format holds only octal escapes built above
  printf "$_fmt"
}

# --- protocol builders: each prints a hex string ---

# l4sum FAMILY SRC DST PROTO L4HEX: the checksum over the pseudo header and the segment (family 4 or 6).
l4sum() {
  case $1 in
    4) csum "$2${3}00$(hexbyte "$4")$(be16 "$(hexlen "$5")")$5" ;;
    6) csum "$2$3$(be32 "$(hexlen "$5")")000000$(hexbyte "$4")$5" ;;
    *) return 1 ;;
  esac
}

# tcp_hdr SPORT DPORT SEQ ACK FLAGS OPTS: a TCP header with a zero checksum and window 64240.
tcp_hdr() {
  _off=$((5 + $(hexlen "$6") / 4))
  printf '%s' "$(be16 "$1")$(be16 "$2")$(be32 "$3")$(be32 "$4")$(hexbyte "$((_off << 4))")$(hexbyte "$5")faf000000000$6"
}

# tcp_seg FAMILY SRC DST HDR PAYLOAD [BAD]: header plus payload with the checksum filled in at byte 16.
tcp_seg() {
  _seg=$4$5
  case ${6:-} in
    BAD) printf '%s' "$_seg" ;;
    *) splice "$_seg" 32 "$(l4sum "$1" "$2" "$3" 6 "$_seg")" ;;
  esac
}

# ip4 PROTO SRC DST L4HEX: an IPv4 header (DF set, TTL 64, correct header checksum) plus the payload.
ip4() {
  _h="4500$(be16 "$(($(hexlen "$4") + 20))")0001400040$(hexbyte "$1")0000$2$3"
  printf '%s%s' "$(splice "$_h" 20 "$(csum "$_h")")" "$4"
}

# ip6 NEXTHDR SRC DST L4HEX: an IPv6 header (hop limit 64) plus the payload.
ip6() {
  printf '%s%s' "60000000$(be16 "$(hexlen "$4")")$(hexbyte "$1")40$2$3" "$4"
}

# eth DST SRC TYPE BODY: an Ethernet II frame without the FCS.
eth() {
  printf '%s' "$1$2$3$4"
}

# rec SEC USEC FRAME: a pcap per-packet record, cut to the snapshot length.
rec() {
  _frame=$3
  _len=$(hexlen "$_frame")
  _cap=$_len
  if [ "$_cap" -gt "$snaplen" ]; then _cap=$snaplen; fi
  printf '%s%s%s%s%s' "$(le32 "$1")" "$(le32 "$2")" "$(le32 "$_cap")" "$(le32 "$_len")" "$(printf '%s' "$_frame" | cut -c"1-$((_cap * 2))")"
}

mac1=020000000001
mac2=020000000002
a1=0a000001
a2=0a000002
a53=0a000035
v1=20010db8000000000000000000000001
v2=20010db8000000000000000000000002
mss=020405b4

# global header: magic, version 2.4, thiszone 0, sigfigs 0, snaplen, linktype 1 (Ethernet)
all="d4c3b2a102000400$(le32 0)$(le32 0)$(le32 "$snaplen")$(le32 1)"

arp=$(eth ffffffffffff "$mac1" 0806 "000108000604$(be16 1)${mac1}${a1}000000000000${a2}")
all="$all$(rec 1700000000 0 "$arp")"

syn=$(ip4 6 "$a1" "$a2" "$(tcp_seg 4 "$a1" "$a2" "$(tcp_hdr 40000 80 1000 0 2 "$mss")" '')")
all="$all$(rec 1700000000 1000 "$(eth "$mac2" "$mac1" 0800 "$syn")")"

synack=$(ip4 6 "$a2" "$a1" "$(tcp_seg 4 "$a2" "$a1" "$(tcp_hdr 80 40000 5000 1001 18 "$mss")" '')")
all="$all$(rec 1700000000 2500 "$(eth "$mac1" "$mac2" 0800 "$synack")")"

ack=$(ip4 6 "$a1" "$a2" "$(tcp_seg 4 "$a1" "$a2" "$(tcp_hdr 40000 80 1001 5001 16 '')" '')")
all="$all$(rec 1700000000 3000 "$(eth "$mac2" "$mac1" 0800 "$ack")")"

# "GET / HTTP/1.0" CR LF CR LF, 18 bytes
get=474554202f20485454502f312e300d0a0d0a
push=$(ip4 6 "$a1" "$a2" "$(tcp_seg 4 "$a1" "$a2" "$(tcp_hdr 40000 80 1001 5001 24 '')" "$get")")
all="$all$(rec 1700000000 50000 "$(eth "$mac2" "$mac1" 0800 "$push")")"

# DNS query, id 0x1234, recursion desired, example.com A IN
dns=12340100000100000000000007$(printf '%s' 6578616d706c65)03636f6d0000010001
udp=$(printf '%s' "$(be16 53000)$(be16 53)$(be16 $((8 + $(hexlen "$dns"))))0000$dns")
udp=$(splice "$udp" 12 "$(l4sum 4 "$a1" "$a53" 17 "$udp")")
all="$all$(rec 1700000000 120000 "$(eth "$mac2" "$mac1" 0800 "$(ip4 17 "$a1" "$a53" "$udp")")")"

icmp=0800000000010001$(printf '%s' 61626364)
icmp=$(splice "$icmp" 4 "$(csum "$icmp")")
all="$all$(rec 1700000000 130000 "$(eth "$mac2" "$mac1" 0800 "$(ip4 1 "$a1" "$a2" "$icmp")")")"

syn6=$(ip6 6 "$v1" "$v2" "$(tcp_seg 6 "$v1" "$v2" "$(tcp_hdr 40001 80 7000 0 2 '')" '')")
all="$all$(rec 1700000000 140000 "$(eth "$mac2" "$mac1" 86dd "$syn6")")"

# 802.1Q: TPID 0x8100, TCI 0x0064 (VLAN 100), then the real EtherType
all="$all$(rec 1700000000 150000 "$(eth "$mac2" "$mac1" 8100 "00640800$syn")")"

off=$(ip4 6 "$a1" "$a2" "$(tcp_seg 4 "$a1" "$a2" "$(tcp_hdr 40002 8080 9000 0 2 '')" '' BAD)")
all="$all$(rec 1700000001 0 "$(eth "$mac2" "$mac1" 0800 "$off")")"

hex2bin "$all" >"$out"
