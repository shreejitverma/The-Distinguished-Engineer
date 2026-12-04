#!/usr/bin/env bats
# shellcheck disable=SC2016,SC2312 # the single-quoted code belongs to the shell under test; the substitutions feed exact comparisons
# tshark reading the same savefile: display filters, field extraction, stream follow, conversation
# statistics, and the two-pass rule. Outside the shell-matrix container images tshark must be
# installed (a missing tool fails); inside a matrix image without tshark, have_tshark asserts its absence.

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

# have_tshark: succeed when tshark is installed; in a matrix image without tshark, assert that
# tsfields.sh exits 127 under LAB_SHELL when exec cannot find tshark; fail on any host missing tshark.
have_tshark() {
  command -v tshark >/dev/null 2>&1 && return 0
  if [ ! -r /etc/shell-matrix-versions ]; then
    echo "tshark is not installed" >&2
    exit 1
  fi
  run_lab "$LAB/tsfields.sh" "$PCAP" dns dns.id
  [ "$status" -eq 127 ] || {
    echo "tshark is not on PATH here, but tsfields.sh exited $status" >&2
    exit 1
  }
  return 1
}

@test "a display filter sees IPv6 and 802.1Q SYNs that tcp[tcpflags] cannot" {
  have_tshark || return 0
  run_lab "$LAB/tsfields.sh" "$PCAP" 'tcp.flags.syn == 1 && tcp.flags.ack == 0' frame.number tcp.dstport
  [ "$status" -eq 0 ]
  [ "$output" = "2	80
8	80
9	80
10	8080" ]
}

@test "the HTTP dissector pulls the request line out of the segment" {
  have_tshark || return 0
  run_lab "$LAB/tsfields.sh" "$PCAP" 'http.request' http.request.method http.request.uri http.request.version
  [ "$status" -eq 0 ]
  [ "$output" = "GET	/	HTTP/1.0" ]
}

@test "the 802.1Q tag and the DNS query are ordinary filterable fields" {
  have_tshark || return 0
  run_lab "$LAB/tsfields.sh" "$PCAP" 'vlan.id == 100' frame.number vlan.id
  [ "$status" -eq 0 ]
  [ "$output" = "9	100" ]
  run_lab "$LAB/tsfields.sh" "$PCAP" 'dns' dns.qry.name dns.id
  [ "$status" -eq 0 ]
  [ "$output" = "example.com	0x1234" ]
}

@test "tshark tracks state: the tagged SYN is flagged as a retransmission of frame 2" {
  have_tshark || return 0
  run_lab "$LAB/tsfields.sh" "$PCAP" 'tcp.analysis.retransmission' frame.number
  [ "$status" -eq 0 ]
  [ "$output" = 9 ]
}

@test "a capture-filter expression is not a display filter and tshark exits non-zero" {
  have_tshark || return 0
  run_lab "$LAB/tsfields.sh" "$PCAP" 'tcp port 80' frame.number
  [ "$status" -ne 0 ]
  [[ $output == *"unexpected"* ]]
}

@test "-z follow,tcp,ascii,0 reassembles the client's bytes with a length line" {
  have_tshark || return 0
  run_lab_c 'tshark -n -r "$1" -q -z follow,tcp,ascii,0 2>/dev/null' sh "$PCAP"
  [ "$status" -eq 0 ]
  [[ $output == *"Node 0: 10.0.0.1:40000"* ]]
  [[ $output == *"Node 1: 10.0.0.2:80"* ]]
  [[ $output == *$'\n18\nGET / HTTP/1.0'* ]]
}

@test "-z conv,tcp lists three conversations, one of them IPv6" {
  have_tshark || return 0
  run_lab_c 'tshark -n -r "$1" -q -z conv,tcp 2>/dev/null | grep -c "<->"' sh "$PCAP"
  [ "$status" -eq 0 ]
  [ "$output" = 3 ]
  run_lab_c 'tshark -n -r "$1" -q -z conv,tcp 2>/dev/null | grep "<->" | grep -c "2001:db8::1"' sh "$PCAP"
  [ "$output" = 1 ]
}

@test "-2 needs to seek, so it refuses a pipe on standard input" {
  have_tshark || return 0
  run_lab_c 'tshark -n -2 -r - <"$1" 2>&1' sh "$PCAP"
  [ "$status" -ne 0 ]
  [[ $output == *"random access"* ]]
}

@test "-Y with -w -F pcap writes the matching packets and a savefile the hand decoder reads" {
  have_tshark || return 0
  run_lab_c 'tshark -n -r "$1" -Y "tcp.port == 80" -w "$2" -F pcap 2>/dev/null' sh "$PCAP" "$BATS_TEST_TMPDIR/out.pcap"
  [ "$status" -eq 0 ]
  run_lab "$LAB/pcapinfo.sh" "$BATS_TEST_TMPDIR/out.pcap"
  [ "$status" -eq 0 ]
  [ "${output##*$'\n'}" = "packets=6 caplen_total=$((58 + 58 + 54 + 72 + 74 + 62)) len_total=$((58 + 58 + 54 + 72 + 74 + 62))" ]
}

@test "the field names the note uses exist in this tshark's field registry" {
  have_tshark || return 0
  run_lab_c 'tshark -G fields 2>/dev/null | cut -f3 > "$1"' sh "$BATS_TEST_TMPDIR/fields.txt"
  [ "$status" -eq 0 ]
  for f in tcp.stream tcp.flags.syn tcp.analysis.retransmission frame.time_epoch dns.qry.name \
    http.request.method vlan.id tls.handshake.extensions_server_name; do
    run grep -c -x -F "$f" "$BATS_TEST_TMPDIR/fields.txt"
    [ "$output" = 1 ] || {
      echo "missing field: $f" >&3
      return 1
    }
  done
}
