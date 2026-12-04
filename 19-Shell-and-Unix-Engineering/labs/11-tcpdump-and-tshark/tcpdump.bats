#!/usr/bin/env bats
# shellcheck disable=SC2016,SC2312 # the single-quoted code belongs to the shell under test; the substitutions feed exact comparisons
# tcpdump reading the shell-built savefile: filter semantics, the compiled BPF, checksums, time
# stamps, snapshot length, and version differences. Offline only, so no privileges are needed.
# Outside the shell-matrix container images tcpdump must be installed (a missing tool fails);
# inside a matrix image without tcpdump, have_tcpdump asserts its absence and pcapfilter's fail-closed exit.

setup_file() {
  load ../lib/lab
  run_lab "$BATS_TEST_DIRNAME/mkpcap.sh" "$BATS_FILE_TMPDIR/t.pcap"
  [ "$status" -eq 0 ]
}

setup() {
  load ../lib/lab
  LAB=$BATS_TEST_DIRNAME
  PCAP=$BATS_FILE_TMPDIR/t.pcap
  export TZ=UTC0
}

# have_tcpdump: succeed when tcpdump is installed; in a matrix image without tcpdump, assert
# absence and pcapfilter's fail-closed status under LAB_SHELL; fail on any host missing tcpdump.
have_tcpdump() {
  command -v tcpdump >/dev/null 2>&1 && return 0
  if [ ! -r /etc/shell-matrix-versions ]; then
    echo "tcpdump is not installed" >&2
    exit 1
  fi
  run_lab_c 'tcpdump --version'
  [ "$status" -eq 127 ] || {
    echo "tcpdump is not on PATH here, but the shell under test exited $status" >&2
    exit 1
  }
  run_lab "$LAB/pcapfilter.sh" "$PCAP" tcp
  [ "$status" -eq 1 ] || {
    echo "pcapfilter.sh did not fail closed without tcpdump (status $status, output $output)" >&2
    exit 1
  }
  return 1
}

# expect COUNT EXPR [FILE]: the filter selects exactly COUNT packets of FILE (default $PCAP)
expect() {
  run_lab "$LAB/pcapfilter.sh" "${3:-$PCAP}" "$2"
  [ "$status" -eq 0 ] || {
    echo "filter failed: $2: $output" >&3
    return 1
  }
  [ "$output" = "$1" ] || {
    echo "filter '$2': expected $1, got $output" >&3
    return 1
  }
}

@test "tcpdump reads ten frames from the file" {
  have_tcpdump || return 0
  run_lab_c 'tcpdump -n -r "$1" 2>/dev/null | wc -l | tr -d " "' sh "$PCAP"
  [ "$status" -eq 0 ]
  [ "$output" = 10 ]
}

@test "the printed lines begin as the note shows, in file order" {
  have_tcpdump || return 0
  run_lab_c 'tcpdump -n -r "$1" 2>/dev/null' sh "$PCAP"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 10 ]
  want=(
    "22:13:20.000000 ARP, Request who-has 10.0.0.2 tell 10.0.0.1, length 28"
    "22:13:20.001000 IP 10.0.0.1.40000 > 10.0.0.2.80: Flags [S], seq 1000,"
    "22:13:20.002500 IP 10.0.0.2.80 > 10.0.0.1.40000: Flags [S.], seq 5000, ack 1001,"
    "22:13:20.003000 IP 10.0.0.1.40000 > 10.0.0.2.80: Flags [.], ack 1,"
    "22:13:20.050000 IP 10.0.0.1.40000 > 10.0.0.2.80: Flags [P.], seq 1:19, ack 1,"
    "22:13:20.120000 IP 10.0.0.1.53000 > 10.0.0.53.53: 4660+ A? example.com. (29)"
    "22:13:20.130000 IP 10.0.0.1 > 10.0.0.2: ICMP echo request, id 1, seq 1, length 12"
    "22:13:20.140000 IP6 2001:db8::1.40001 > 2001:db8::2.80: Flags [S], seq 7000,"
    "22:13:20.150000 IP 10.0.0.1.40000 > 10.0.0.2.80: Flags [S], seq 1000,"
    "22:13:21.000000 IP 10.0.0.1.40002 > 10.0.0.2.8080: Flags [S], seq 9000,"
  )
  for i in "${!want[@]}"; do
    [[ ${lines[i]} == "${want[i]}"* ]] || {
      echo "line $((i + 1)): ${lines[i]}" >&3
      return 1
    }
  done
}

@test "the filter language selects by protocol, port, flag bit and length" {
  have_tcpdump || return 0
  expect 6 'tcp'
  expect 4 'not tcp'
  expect 7 'tcp or udp'
  expect 7 'ip'
  expect 1 'ip6'
  expect 1 'arp'
  expect 1 'icmp'
  expect 1 'udp port 53'
  expect 1 'ether[0] & 1 != 0'
  expect 2 'less 50'
  expect 3 'greater 70'
  expect 0 'ip[0] & 0xf != 5'
  expect 2 'tcp[tcpflags] & (tcp-syn|tcp-ack) == tcp-syn'
  expect 1 'tcp port 80 and (((ip[2:2] - ((ip[0]&0xf)<<2)) - ((tcp[12]&0xf0)>>2)) != 0)'
}

@test "tcp[13] and tcp[tcpflags] read IPv4 only, so the IPv6 and 802.1Q SYNs are invisible to them" {
  have_tcpdump || return 0
  expect 3 'tcp[13] & 2 != 0'
  expect 1 'ip6 and tcp'
  expect 1 'ip6[6] == 6 and ip6[53] & 2 != 0'
  expect 1 'vlan and tcp'
}

@test "tcp port 80 skips the tagged frame until the expression says vlan" {
  have_tcpdump || return 0
  expect 5 'tcp port 80'
  expect 1 'vlan and tcp port 80'
  expect 7 'ip'
}

@test "and and or have equal precedence and group left to right: a or b and c is (a or b) and c" {
  have_tcpdump || return 0
  expect 0 'icmp or udp and port 80'
  expect 0 '(icmp or udp) and port 80'
  expect 1 'icmp or (udp and port 80)'
}

@test "an unquoted bracket that matches no file stays literal in every shell except native zsh" {
  mkdir "$BATS_TEST_TMPDIR/empty"
  run_lab_c 'cd "$1" && printf "%s\n" tcp[13]' sh "$BATS_TEST_TMPDIR/empty"
  case $(lab_shell_family) in
    zsh)
      [ "$status" -ne 0 ]
      [[ $output == *"no matches found"* ]]
      ;;
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      [ "$status" -eq 0 ]
      [ "$output" = "tcp[13]" ]
      ;;
    *) false ;;
  esac
}

@test "a filter that tcpdump rejects is a failure of the wrapper, never a count of zero" {
  have_tcpdump || return 0
  run_lab "$LAB/pcapfilter.sh" "$PCAP" 'tcp port'
  [ "$status" -eq 1 ]
  [[ $output == *"tcpdump rejected the filter"* ]]
}

@test "an unquoted expression is split by the shell but tcpdump concatenates the words" {
  have_tcpdump || return 0
  run_lab_c 'tcpdump -n -r "$1" tcp port 80 2>/dev/null | wc -l | tr -d " "' sh "$PCAP"
  [ "$status" -eq 0 ]
  [ "$output" = 5 ]
}

@test "an unquoted bracket expression is a glob: the shell hands tcpdump a file name" {
  : >"$BATS_TEST_TMPDIR/tcp1"
  run_lab_c 'cd "$1" && printf "%s\n" tcp[13] "tcp[13]"' sh "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = "tcp1
tcp[13]" ]
}

@test "-r - reads a savefile from a pipe" {
  have_tcpdump || return 0
  run_lab_c 'cat "$1" | tcpdump -n -r - 2>/dev/null | wc -l | tr -d " "' sh "$PCAP"
  [ "$status" -eq 0 ]
  [ "$output" = 10 ]
}

@test "-d shows the compiled BPF: both EtherTypes for tcp port 80 and no 802.1Q branch" {
  have_tcpdump || return 0
  run_lab_c 'tcpdump -n -r "$1" -d "$2" 2>/dev/null' sh "$PCAP" 'tcp port 80'
  [ "$status" -eq 0 ]
  [[ $output =~ jeq\ +\#0x86dd ]]
  [[ $output =~ jeq\ +\#0x800 ]]
  [[ $output =~ ret\ +\#262144 ]]
  [[ $output =~ ret\ +\#0 ]]
  [[ ! $output =~ 0x8100 ]]
}

@test "-d for vlan and tcp port 80 tests EtherType 0x8100 first" {
  have_tcpdump || return 0
  run_lab_c 'tcpdump -n -r "$1" -d "$2" 2>/dev/null' sh "$PCAP" 'vlan and tcp port 80'
  [ "$status" -eq 0 ]
  [[ $output =~ jeq\ +\#0x8100 ]]
}

@test "-ddd starts with the instruction count that -d lists" {
  have_tcpdump || return 0
  run_lab_c 'tcpdump -n -r "$1" -d "$2" 2>/dev/null | wc -l | tr -d " "' sh "$PCAP" 'tcp port 80'
  [ "$status" -eq 0 ]
  listed=$output
  run_lab_c 'tcpdump -n -r "$1" -ddd "$2" 2>/dev/null | head -n 1' sh "$PCAP" 'tcp port 80'
  [ "$status" -eq 0 ]
  [ "$output" = "$listed" ]
}

@test "-O keeps a redundant test that the optimizer removes" {
  have_tcpdump || return 0
  run_lab_c 'tcpdump -n -r "$1" -d "$2" 2>/dev/null | wc -l | tr -d " "' sh "$PCAP" 'ip proto 6 and ip proto 6'
  [ "$status" -eq 0 ]
  optimized=$output
  run_lab_c 'tcpdump -n -O -r "$1" -d "$2" 2>/dev/null | wc -l | tr -d " "' sh "$PCAP" 'ip proto 6 and ip proto 6'
  [ "$status" -eq 0 ]
  [ "$output" -gt "$optimized" ]
}

@test "-v verifies checksums: the zero TCP checksum is flagged and -K silences the check" {
  have_tcpdump || return 0
  run_lab_c 'tcpdump -n -v -r "$1" 2>/dev/null | grep -c "incorrect"' sh "$PCAP"
  [ "$output" = 1 ]
  run_lab_c 'tcpdump -n -v -r "$1" 2>/dev/null | grep "incorrect"' sh "$PCAP"
  [[ $output == *"10.0.0.2.8080"* ]]
  [[ $output == *"cksum 0x0000 (incorrect -> 0xc1f4)"* ]]
  run_lab_c 'tcpdump -n -v -r "$1" 2>/dev/null | grep -c "(correct)"' sh "$PCAP"
  [ "$output" = 6 ]
  run_lab_c 'tcpdump -n -v -K -r "$1" 2>/dev/null | grep -c "incorrect"' sh "$PCAP"
  [ "$output" = 0 ]
}

@test "-e shows the 802.1Q tag that the default line hides" {
  have_tcpdump || return 0
  run_lab_c 'tcpdump -n -e -r "$1" 2>/dev/null | grep -c "vlan 100"' sh "$PCAP"
  [ "$output" = 1 ]
  run_lab_c 'tcpdump -n -r "$1" 2>/dev/null | grep -c "vlan"' sh "$PCAP"
  [ "$output" = 0 ]
}

@test "time stamps print in local time, so the same frame differs by time zone" {
  have_tcpdump || return 0
  run_lab_c 'TZ=EST5 tcpdump -n -tttt -r "$1" 2>/dev/null | head -n 1' sh "$PCAP"
  [[ $output == "2023-11-14 17:13:20.000000 ARP"* ]]
  run_lab_c 'TZ=UTC0 tcpdump -n -tttt -r "$1" 2>/dev/null | head -n 1' sh "$PCAP"
  [[ $output == "2023-11-14 22:13:20.000000 ARP"* ]]
}

@test "-tt is epoch seconds, -ttt is a delta from the previous line, -ttttt from the first" {
  have_tcpdump || return 0
  run_lab_c 'tcpdump -n -tt -r "$1" 2>/dev/null | sed -n 2p' sh "$PCAP"
  [[ $output == "1700000000.001000 IP 10.0.0.1.40000 > 10.0.0.2.80: Flags [S]"* ]]
  run_lab_c 'tcpdump -n -ttt -r "$1" 2>/dev/null | sed -n 3p' sh "$PCAP"
  [[ $output == *"00:00:00.001500 IP 10.0.0.2.80 > 10.0.0.1.40000: Flags [S.]"* ]]
  run_lab_c 'tcpdump -n -ttttt -r "$1" 2>/dev/null | sed -n 3p' sh "$PCAP"
  [[ $output == *"00:00:00.002500 IP 10.0.0.2.80 > 10.0.0.1.40000: Flags [S.]"* ]]
}

@test "--nano widens the printed fraction to nine digits" {
  have_tcpdump || return 0
  run_lab_c 'tcpdump -n --nano -r "$1" 2>/dev/null | sed -n 2p' sh "$PCAP"
  [[ $output == "22:13:20.001000000 IP 10.0.0.1.40000"* ]]
}

@test "a savefile cut at 40 bytes prints [|proto] and hides the TCP flags from the filter" {
  have_tcpdump || return 0
  run_lab "$LAB/mkpcap.sh" "$BATS_TEST_TMPDIR/s40.pcap" 40
  [ "$status" -eq 0 ]
  run_lab_c 'tcpdump -n -r "$1" 2>/dev/null | grep -c "\[|tcp\]"' sh "$BATS_TEST_TMPDIR/s40.pcap"
  [ "$output" = 6 ]
  run_lab_c 'tcpdump -n -r "$1" 2>/dev/null | grep -c "\[|arp\]"' sh "$BATS_TEST_TMPDIR/s40.pcap"
  [ "$output" = 1 ]
  expect 6 'tcp' "$BATS_TEST_TMPDIR/s40.pcap"
  expect 4 'tcp port 80' "$BATS_TEST_TMPDIR/s40.pcap"
  expect 0 'tcp[13] & 2 != 0' "$BATS_TEST_TMPDIR/s40.pcap"
  expect 3 'tcp[13] & 2 != 0'
}

@test "-w writes only the selected packets, in a savefile the hand decoder reads" {
  have_tcpdump || return 0
  run_lab_c 'tcpdump -n -r "$1" -w "$2" -- "tcp port 80" 2>/dev/null' sh "$PCAP" "$BATS_TEST_TMPDIR/out.pcap"
  [ "$status" -eq 0 ]
  run_lab "$LAB/pcapinfo.sh" "$BATS_TEST_TMPDIR/out.pcap"
  [ "$status" -eq 0 ]
  [[ $output == *"snaplen=262144 linktype=1"* ]]
  [ "${output##*$'\n'}" = "packets=5 caplen_total=$((58 + 58 + 54 + 72 + 74)) len_total=$((58 + 58 + 54 + 72 + 74))" ]
}

@test "--count prints the packet count on current tcpdump but 0 on the Apple build measured here" {
  have_tcpdump || return 0
  run_lab_c 'tcpdump --version 2>&1 | head -n 1' sh
  version=$output
  run_lab_c 'tcpdump --count -r "$1" 2>/dev/null' sh "$PCAP"
  [ "$status" -eq 0 ]
  case $version in
    *Apple*) [ "$output" = "0 packets" ] ;;
    *"tcpdump version 4."* | *"tcpdump version 5."*) [ "$output" = "10 packets" ] ;;
    *) false ;;
  esac
}

@test "--lengths is rejected before tcpdump 5 (measured on 4.99.1 and 4.99.7) and accepted from 5 on" {
  have_tcpdump || return 0
  run_lab_c 'tcpdump --version 2>&1 | head -n 1' sh
  version=$output
  run_lab_c 'tcpdump --lengths -n -r "$1" >/dev/null 2>&1' sh "$PCAP"
  case $version in
    *"tcpdump version 4."*) [ "$status" -ne 0 ] ;;
    *"tcpdump version 5."*) [ "$status" -eq 0 ] ;;
    *) false ;;
  esac
}
