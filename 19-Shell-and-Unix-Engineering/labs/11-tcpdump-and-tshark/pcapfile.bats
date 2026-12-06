#!/usr/bin/env bats
# shellcheck disable=SC2312 # the command substitutions feed comparisons that fail on any wrong value, so a masked status cannot pass
# The savefile layer: a pcap built by shell arithmetic and printf, and decoded again by hand.
# Needs only od, printf, cut, tr and wc, no capture tool and no privileges.

setup_file() {
  load ../lib/lab
  run_lab "$BATS_TEST_DIRNAME/mkpcap.sh" "$BATS_FILE_TMPDIR/t.pcap"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

setup() {
  load ../lib/lab
  LAB=$BATS_TEST_DIRNAME
  PCAP=$BATS_TEST_TMPDIR/t.pcap
  FULL_PCAP=$BATS_FILE_TMPDIR/t.pcap
}

# build [SNAPLEN]: write the ten-frame savefile to $PCAP under the shell being tested.
build() {
  run_lab "$LAB/mkpcap.sh" "$PCAP" "$@"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "mkpcap writes 775 bytes that start with the little-endian classic file header" {
  [ "$(wc -c <"$FULL_PCAP" | tr -d ' ')" -eq 775 ]
  # magic d4c3b2a1, version 2.4, zone 0, sigfigs 0, snaplen 262144, linktype 1
  want=d4c3b2a1"02000400""00000000""00000000""00000400""01000000"
  [ "$(od -An -v -tx1 -N 24 "$FULL_PCAP" | tr -d " \n")" = "$want" ]
}

@test "pcapinfo decodes the header and all ten records, with the real lengths" {
  run_lab "$LAB/pcapinfo.sh" "$FULL_PCAP"
  [ "$status" -eq 0 ]
  expected='magic=d4c3b2a1 order=little resolution=micro version=2.4 snaplen=262144 linktype=1
1 ts=1700000000.000000 caplen=42 len=42 ethertype=0806
2 ts=1700000000.001000 caplen=58 len=58 ethertype=0800
3 ts=1700000000.002500 caplen=58 len=58 ethertype=0800
4 ts=1700000000.003000 caplen=54 len=54 ethertype=0800
5 ts=1700000000.050000 caplen=72 len=72 ethertype=0800
6 ts=1700000000.120000 caplen=71 len=71 ethertype=0800
7 ts=1700000000.130000 caplen=46 len=46 ethertype=0800
8 ts=1700000000.140000 caplen=74 len=74 ethertype=86dd
9 ts=1700000000.150000 caplen=62 len=62 ethertype=8100
10 ts=1700000001.000000 caplen=54 len=54 ethertype=0800
packets=10 caplen_total=591 len_total=591'
  [ "$output" = "$expected" ]
}

@test "a snapshot length cuts caplen but keeps len, and the header records it" {
  build 40
  run_lab "$LAB/pcapinfo.sh" "$PCAP"
  [ "$status" -eq 0 ]
  [[ $output == *"snaplen=40 linktype=1"* ]]
  [[ $output == *$'\n1 ts=1700000000.000000 caplen=40 len=42 ethertype=0806\n'* ]]
  [[ $output == *$'\n2 ts=1700000000.001000 caplen=40 len=58 ethertype=0800\n'* ]]
  [ "${output##*$'\n'}" = "packets=10 caplen_total=400 len_total=591" ]
}

@test "the magic number alone selects byte order and time stamp resolution" {
  # a big-endian, nanosecond file written by hand: one 4-byte packet at 1.000001000 s
  printf '\241\262\074\115\000\002\000\004\000\000\000\000\000\000\000\000\000\000\377\377\000\000\000\001' >"$PCAP"
  printf '\000\000\000\001\000\000\003\350\000\000\000\004\000\000\000\004\336\255\276\357' >>"$PCAP"
  run_lab "$LAB/pcapinfo.sh" "$PCAP"
  [ "$status" -eq 0 ]
  [ "$output" = "magic=a1b23c4d order=big resolution=nano version=2.4 snaplen=65535 linktype=1
1 ts=1.000001000 caplen=4 len=4 ethertype=none
packets=1 caplen_total=4 len_total=4" ]
}

@test "a pcapng file is not a classic pcap file and is refused with status 2" {
  # the pcapng Section Header Block type is 0x0a0d0d0a; pad past the 24-byte header check
  printf '\012\015\015\012' >"$PCAP"
  head -c 28 /dev/zero >>"$PCAP"
  run_lab "$LAB/pcapinfo.sh" "$PCAP"
  [ "$status" -eq 2 ]
  [[ $output == *"first four bytes 0a0d0d0a"* ]]
}

@test "a savefile cut in the middle of a packet is refused with status 3" {
  head -c 100 "$FULL_PCAP" >"$PCAP.cut"
  run_lab "$LAB/pcapinfo.sh" "$PCAP.cut"
  [ "$status" -eq 3 ]
  [[ $output == *"packet 2 claims 58 bytes but the file ends first"* ]]
}

@test "a missing file is a failure, not an empty capture" {
  run_lab "$LAB/pcapinfo.sh" "$BATS_TEST_TMPDIR/absent.pcap"
  [ "$status" -eq 3 ]
  [[ $output == *"shorter than the 24-byte file header"* ]]
}
