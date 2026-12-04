#!/usr/bin/env bats
# Lab 20: ss and socket states.
# Pure-text tests (state codes, spellings, fixtures) run everywhere under every shell and awk.
# Live tests put real loopback sockets into known states with sockstate.c and read them back:
# through /proc/net/tcp and ss on Linux, through the helper's lsof descriptors on macOS.

# shellcheck disable=SC2016,SC2312 # run_lab_c code belongs to the shell under test; val and queues_of only read, and an empty result fails the comparison

setup() {
  load ../lib/lab
  TCPSTATES="$BATS_TEST_DIRNAME/tcpstates.sh"
  HELPER="$BATS_TEST_TMPDIR/sockstate"
  HELPER_PID=
}

teardown() {
  stop_helper
}

stop_helper() {
  if [ -n "$HELPER_PID" ]; then
    kill "$HELPER_PID" 2>/dev/null || true
    wait "$HELPER_PID" 2>/dev/null || true
    HELPER_PID=
  fi
}

# build_helper: compile sockstate.c; a missing compiler fails the test.
build_helper() {
  "${CC:-cc}" -O2 -Wall -Wextra -Werror -o "$HELPER" "$BATS_TEST_DIRNAME/sockstate.c"
}

# start_helper ARG...: run the helper and wait for its "ready" line.
start_helper() {
  OUT="$BATS_TEST_TMPDIR/helper.out"
  if [ "$#" -eq 1 ] && [ "$1" = timewait ]; then
    "$HELPER" "$1" >"$OUT" || return 1
    grep -q '^ready$' "$OUT"
    return
  fi
  "$HELPER" "$@" >"$OUT" 2>&1 3>&- &
  HELPER_PID=$!
  lab_poll 10 grep -q '^ready$' "$OUT" || {
    cat "$OUT" >&3
    return 1
  }
}

# val KEY: value of KEY=VALUE from the helper's output
val() {
  sed -n "s/^$1=//p" "$OUT"
}

# pick_sources: which readers exist here; each is exercised, none is skipped.
pick_sources() {
  case $(uname -s) in
    Linux) SOURCES=(proc ss) ;;
    Darwin) SOURCES=(lsof) ;;
    *) return 1 ;;
  esac
}

# check_rows SOURCE FILE EXPECTED: normalize FILE with every awk installed here and compare
check_rows() {
  local awk_cmd awks
  awks=$(lab_awks)
  [ -n "$awks" ]
  while IFS= read -r awk_cmd; do
    export AWK="$awk_cmd"
    run_lab "$TCPSTATES" rows "$1" "$2"
    unset AWK
    [ "$status" -eq 0 ]
    if [ "$output" != "$3" ]; then
      printf 'awk %s gave:\n%s\n' "$awk_cmd" "$output" >&3
      return 1
    fi
  done <<<"$awks"
}

# queues_are SOURCE LPORT RPORT "RECVQ SENDQ": succeed while the socket pair has exactly those queues
queues_are() {
  [ "$(queues_of "$1" "$2" "$3")" = "$4" ]
}

# snapshot SOURCE: read a system socket table, or the helper's descriptors.
snapshot() {
  case $1 in
    lsof) run_lab "$TCPSTATES" snapshot lsof "$HELPER_PID" ;;
    *) run_lab "$TCPSTATES" snapshot "$1" ;;
  esac
}

# state_is SOURCE LPORT RPORT STATE: succeed while that socket pair is in STATE
state_is() {
  snapshot "$1"
  [ "$status" -eq 0 ] || return 1
  printf '%s\n' "$output" | awk -v l="$2" -v r="$3" -v s="$4" '$2 == l && $3 == r && $1 == s { f = 1 } END { exit !f }'
}

# queues_of SOURCE LPORT RPORT: print "RECVQ SENDQ" of that socket pair
queues_of() {
  snapshot "$1" >/dev/null
  [ "$status" -eq 0 ] || return 1
  printf '%s\n' "$output" | awk -v l="$2" -v r="$3" '$2 == l && $3 == r { print $4, $5; exit }'
}

# expect_state SOURCE LPORT RPORT STATE: wait up to 10 s for the state, else dump the snapshot and fail
expect_state() {
  lab_poll 10 state_is "$@" || {
    printf 'expected %s %s -> %s as %s; last snapshot:\n%s\n' "$1" "$2" "$3" "$4" "$output" >&3
    return 1
  }
}

# ---------- text-only tests: every shell, every awk ----------

@test "name maps every Linux sk_state code of include/net/tcp_states.h" {
  expected='01 ESTABLISHED
02 SYN_SENT
03 SYN_RECV
04 FIN_WAIT1
05 FIN_WAIT2
06 TIME_WAIT
07 CLOSE
08 CLOSE_WAIT
09 LAST_ACK
0A LISTEN
0B CLOSING
0C NEW_SYN_RECV
0D BOUND_INACTIVE'
  got=
  for code in 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D; do
    run_lab "$TCPSTATES" name "$code"
    [ "$status" -eq 0 ]
    got="$got$code $output
"
  done
  [ "$got" = "$expected
" ]
}

@test "name rejects codes outside 01..0D and accepts lower-case hex" {
  run_lab "$TCPSTATES" name 00
  [ "$output" = UNKNOWN ]
  run_lab "$TCPSTATES" name 0E
  [ "$output" = UNKNOWN ]
  run_lab "$TCPSTATES" name zz
  [ "$output" = UNKNOWN ]
  run_lab "$TCPSTATES" name 0a
  [ "$output" = LISTEN ]
}

@test "canon folds the spellings of ss, BSD netstat, and net-tools onto one name" {
  # shellcheck disable=SC2312 # the table is the oracle; each run asserts its own status
  while read -r spelling want; do
    run_lab "$TCPSTATES" canon "$spelling"
    [ "$status" -eq 0 ]
    if [ "$output" != "$want" ]; then
      printf '%s -> %s, wanted %s\n' "$spelling" "$output" "$want" >&3
      false
    fi
  done <<'EOF'
ESTAB ESTABLISHED
ESTABLISHED ESTABLISHED
SYN-SENT SYN_SENT
SYN_SENT SYN_SENT
SYN-RECV SYN_RECV
SYN_RCVD SYN_RECV
SYN_RECV SYN_RECV
FIN-WAIT-1 FIN_WAIT1
FIN_WAIT_1 FIN_WAIT1
FIN_WAIT1 FIN_WAIT1
FIN-WAIT-2 FIN_WAIT2
FIN_WAIT_2 FIN_WAIT2
FIN_WAIT2 FIN_WAIT2
TIME-WAIT TIME_WAIT
TIME_WAIT TIME_WAIT
UNCONN CLOSE
CLOSED CLOSE
CLOSE CLOSE
CLOSE-WAIT CLOSE_WAIT
LAST-ACK LAST_ACK
LISTEN LISTEN
CLOSING CLOSING
EOF
}

@test "rows decodes a /proc/net/tcp fixture: ports, queues, and hex states" {
  # Synthetic lines laid out like tcp4_seq_show in net/ipv4/tcp_ipv4.c; tx_queue is before rx_queue.
  f="$BATS_TEST_TMPDIR/proc_net_tcp"
  {
    printf '%s\n' '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode'
    printf '%s\n' '   0: 0100007F:1F90 00000000:0000 0A 00000000:00000002 00:00000000 00000000  1000        0 12345 1 0000000000000000 100 0 0 10 0'
    printf '%s\n' '   1: 0100007F:C350 0100007F:1F90 01 00000000:000003E8 00:00000000 00000000  1000        0 12346 1 0000000000000000 20 4 30 10 -1'
    printf '%s\n' '   2: 0100007F:C351 0100007F:1F90 06 00000000:00000000 03:0000E8E4 00000000     0        0 0 3 0000000000000000'
    printf '%s\n' '   3: 0100007F:C352 0100007F:1F90 01 0000FFFF:00000000 01:00000020 00000000  1000        0 12347 1 0000000000000000 20 4 30 10 -1'
  } >"$f"
  check_rows proc "$f" "LISTEN 8080 0 2 0
ESTABLISHED 50000 8080 1000 0
TIME_WAIT 50001 8080 0 0
ESTABLISHED 50002 8080 0 65535"
}

@test "rows decodes an ss -H -tan fixture, including IPv6 and wildcard peers" {
  f="$BATS_TEST_TMPDIR/ss_out"
  {
    printf '%s\n' 'LISTEN     2      1          127.0.0.1:8080       0.0.0.0:*'
    printf '%s\n' 'ESTAB      1000   0          127.0.0.1:50000      127.0.0.1:8080'
    printf '%s\n' 'TIME-WAIT  0      0          127.0.0.1:50001      127.0.0.1:8080'
    printf '%s\n' 'FIN-WAIT-2 0      0          127.0.0.1:50002      127.0.0.1:8080'
    printf '%s\n' 'UNCONN     0      0              [::1]:5353               [::]:*    users:(("x",pid=1,fd=3))'
  } >"$f"
  check_rows ss "$f" "LISTEN 8080 0 2 1
ESTABLISHED 50000 8080 1000 0
TIME_WAIT 50001 8080 0 0
FIN_WAIT2 50002 8080 0 0
CLOSE 5353 0 0 0"
}

@test "rows decodes a BSD netstat -an -p tcp fixture and ignores header lines" {
  f="$BATS_TEST_TMPDIR/netstat_out"
  {
    printf '%s\n' 'Active Internet connections (including servers)'
    printf '%s\n' 'Proto Recv-Q Send-Q  Local Address          Foreign Address        (state)'
    printf '%s\n' 'tcp4       0      0  127.0.0.1.8080         *.*                    LISTEN'
    printf '%s\n' 'tcp4    1000      0  127.0.0.1.50000        127.0.0.1.8080         ESTABLISHED'
    printf '%s\n' 'tcp4       0      0  127.0.0.1.50001        127.0.0.1.8080         TIME_WAIT'
    printf '%s\n' 'tcp4       0      0  127.0.0.1.50002        127.0.0.1.8080         FIN_WAIT_2'
    printf '%s\n' 'tcp6       0      0  ::1.50003              ::1.8080               SYN_RCVD'
  } >"$f"
  check_rows netstat "$f" "LISTEN 8080 0 0 0
ESTABLISHED 50000 8080 1000 0
TIME_WAIT 50001 8080 0 0
FIN_WAIT2 50002 8080 0 0
SYN_RECV 50003 8080 0 0"
}

@test "rows decodes lsof descriptor fields, half-closed states, and socket-buffer counts" {
  f="$BATS_TEST_TMPDIR/lsof_out"
  cat >"$f" <<'EOF'
p1234
f3
n127.0.0.1:8080
TST=LISTEN
TQR=0
TQS=0
f4
n127.0.0.1:50000->127.0.0.1:8080
TST=FIN_WAIT_2
TQR=0
TQS=0
f5
n127.0.0.1:8080->127.0.0.1:50000
TST=CLOSE_WAIT
TQR=1000
TQS=0
f6
n[::1]:50001->[::1]:8080
TST=TIME_WAIT
TQR=0
TQS=0
EOF
  check_rows lsof "$f" "LISTEN 8080 0 0 0
FIN_WAIT2 50000 8080 0 0
CLOSE_WAIT 8080 50000 1000 0
TIME_WAIT 50001 8080 0 0"
}

@test "count turns rows into the classic state histogram" {
  printf '%s\n' "ESTABLISHED 1 2 0 0" "TIME_WAIT 3 4 0 0" "ESTABLISHED 5 6 0 0" "LISTEN 7 0 0 0" "ESTABLISHED 8 9 0 0" >"$BATS_TEST_TMPDIR/rows"
  run_lab "$TCPSTATES" count "$BATS_TEST_TMPDIR/rows"
  [ "$status" -eq 0 ]
  [ "$output" = "3 ESTABLISHED
1 LISTEN
1 TIME_WAIT" ]
}

@test "usage errors exit 2 and name no state" {
  run_lab "$TCPSTATES" bogus
  [ "$status" -eq 2 ]
  run_lab "$TCPSTATES" rows nosuchsource
  [ "$status" -eq 2 ]
}

# ---------- live tests: real sockets, real tools ----------

@test "a listener is LISTEN; ss reports the backlog as Send-Q" {
  build_helper
  pick_sources
  start_helper listen 5
  lp=$(val listen_port)
  for src in "${SOURCES[@]}"; do
    expect_state "$src" "$lp" 0 LISTEN
    q=$(queues_of "$src" "$lp" 0)
    case $src in
      ss) [ "$q" = "0 5" ] ;;
      proc | lsof) [ "$q" = "0 0" ] ;;
      *) false ;;
    esac
  done
}

@test "connect plus accept gives ESTABLISHED on both ends and the listener stays LISTEN" {
  build_helper
  pick_sources
  start_helper pair
  lp=$(val listen_port)
  cp=$(val client_port)
  for src in "${SOURCES[@]}"; do
    expect_state "$src" "$cp" "$lp" ESTABLISHED
    expect_state "$src" "$lp" "$cp" ESTABLISHED
    expect_state "$src" "$lp" 0 LISTEN
  done
}

@test "the side that closes first sits in FIN_WAIT2 while the peer that has not closed is CLOSE_WAIT" {
  build_helper
  pick_sources
  case ${SOURCES[0]} in
    lsof) start_helper closewait keep-fds ;;
    *) start_helper closewait ;;
  esac
  lp=$(val listen_port)
  cp=$(val client_port)
  for src in "${SOURCES[@]}"; do
    expect_state "$src" "$lp" "$cp" CLOSE_WAIT
    expect_state "$src" "$cp" "$lp" FIN_WAIT2
  done
}

@test "the active closer is left in TIME_WAIT after its process exits; the passive closer vanishes" {
  build_helper
  pick_sources
  case ${SOURCES[0]} in
    lsof) start_helper timewait keep-fds ;;
    *) start_helper timewait ;;
  esac
  lp=$(val listen_port)
  cp=$(val client_port)
  for src in "${SOURCES[@]}"; do
    expect_state "$src" "$cp" "$lp" TIME_WAIT
    case $src in
      lsof) expect_state lsof "$lp" "$cp" CLOSE ;;
      *)
        snapshot "$src"
        [ "$status" -eq 0 ]
        # The passive closer's socket must be gone once its process exits.
        n=$(printf '%s\n' "$output" | awk -v l="$lp" '$2 == l { n++ } END { print n + 0 }')
        [ "$n" -eq 0 ]
        ;;
    esac
  done
  snapshot "${SOURCES[0]}"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" >"$BATS_TEST_TMPDIR/rows"
  run_lab "$TCPSTATES" count "$BATS_TEST_TMPDIR/rows"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -q '^[1-9][0-9]* TIME_WAIT$'
  if [ "${SOURCES[0]}" = lsof ]; then
    # After the process exits an exclusive bind still sees the active port's reservation.
    stop_helper
    run "$HELPER" bind "$cp"
    [ "$status" -eq 0 ]
    [ "$output" = in-use ]
    run "$HELPER" bind "$lp"
    [ "$status" -eq 0 ]
    [ "$output" = available ]
  fi
}

@test "ss hides TIME-WAIT by default; Darwin uses netstat or the owning descriptor" {
  build_helper
  case $(uname -s) in
    Linux)
      start_helper timewait
      lp=$(val listen_port)
      cp=$(val client_port)
      expect_state ss "$cp" "$lp" TIME_WAIT
      # iproute2 ss.c: SS_CONN removes LISTEN, CLOSE, TIME_WAIT, and SYN_RECV from the default state set
      run_lab_c 'ss -H -tn'
      [ "$status" -eq 0 ]
      [[ $output != *":$cp "* ]]
      run_lab_c 'ss -H -tan'
      [ "$status" -eq 0 ]
      printf '%s\n' "$output" | grep -q ":$cp "
      run_lab_c 'ss -H -tn state time-wait'
      [ "$status" -eq 0 ]
      printf '%s\n' "$output" | grep -q ":$cp "
      run_lab_c 'ss -H -tano state time-wait'
      [ "$status" -eq 0 ]
      printf '%s\n' "$output" | grep ":$cp " | grep -q 'timer:(timewait,'
      ;;
    Darwin)
      start_helper timewait keep-fds
      lp=$(val listen_port)
      cp=$(val client_port)
      expect_state lsof "$cp" "$lp" TIME_WAIT
      snapshot netstat
      [ "$status" -eq 0 ]
      # Use the live listener to check whether netstat can see this helper's sockets.
      if printf '%s\n' "$output" | grep -q "^LISTEN $lp 0 "; then
        run_lab_c 'netstat -n -p tcp'
        [ "$status" -eq 0 ]
        printf '%s\n' "$output" | grep -q "[.]$cp .*TIME_WAIT"
      else
        run_lab_c 'netstat -n -p tcp'
        [ "$status" -eq 0 ]
        run grep -q "[.]$cp .*TIME_WAIT" <<<"$output"
        [ "$status" -eq 1 ]
      fi
      ;;
    *) false ;;
  esac
}

@test "ss -l lists listeners; Darwin uses netstat -a or lsof" {
  build_helper
  case $(uname -s) in
    Linux)
      start_helper listen 3
      lp=$(val listen_port)
      run_lab_c 'ss -H -tn'
      [ "$status" -eq 0 ]
      [[ $output != *":$lp "* ]]
      run_lab_c 'ss -H -tln'
      [ "$status" -eq 0 ]
      printf '%s\n' "$output" | grep -q "^LISTEN .*:$lp "
      ;;
    Darwin)
      start_helper pair
      lp=$(val listen_port)
      cp=$(val client_port)
      expect_state lsof "$lp" 0 LISTEN
      expect_state lsof "$lp" "$cp" ESTABLISHED
      run_lab_c 'netstat -n -p tcp'
      [ "$status" -eq 0 ]
      if printf '%s\n' "$output" | grep -q "[.]$lp .*LISTEN"; then
        return 1
      fi
      if printf '%s\n' "$output" | grep -q "[.]$lp .*[.]$cp .*ESTABLISHED"; then
        expect_state netstat "$lp" 0 LISTEN
      else
        snapshot netstat
        [ "$status" -eq 0 ]
        [[ $output != *"LISTEN $lp 0 "* ]]
        [[ $output != *"ESTABLISHED $lp $cp "* ]]
      fi
      ;;
    *) false ;;
  esac
}

@test "Recv-Q of a connected socket is unread bytes; the sender's Send-Q drains to 0 once ACKed" {
  build_helper
  pick_sources
  start_helper queue 1000
  lp=$(val listen_port)
  cp=$(val client_port)
  for src in "${SOURCES[@]}"; do
    expect_state "$src" "$lp" "$cp" ESTABLISHED
    lab_poll 10 queues_are "$src" "$lp" "$cp" "1000 0" || {
      printf '%s: server queues were "%s"\n' "$src" "$(queues_of "$src" "$lp" "$cp")" >&3
      false
    }
    lab_poll 10 queues_are "$src" "$cp" "$lp" "0 0"
  done
}

@test "a stalled peer shows as Recv-Q > 0 on the reader, and Send-Q > 0 on the Linux writer" {
  build_helper
  pick_sources
  start_helper stall
  lp=$(val listen_port)
  cp=$(val client_port)
  [ "$(val sent)" -gt 0 ]
  for src in "${SOURCES[@]}"; do
    expect_state "$src" "$cp" "$lp" ESTABLISHED
    cq=$(queues_of "$src" "$cp" "$lp")
    sq=$(queues_of "$src" "$lp" "$cp")
    [ "${sq%% *}" -gt 0 ]
    case $(uname -s) in
      Linux) [ "${cq#* }" -gt 0 ] ;;
      # lsof on macOS 27.3 showed QS=0 on the writer even after EAGAIN, so no Send-Q claim is made there
      Darwin) : ;;
      *) false ;;
    esac
  done
}

@test "an accept queue that nobody drains: backlog 1 completes N+1 handshakes on Linux" {
  build_helper
  case $(uname -s) in
    Linux)
      start_helper backlog 1 3
      lp=$(val listen_port)
      [ "$(val client1_connected)" = 1 ]
      [ "$(val client2_connected)" = 1 ]
      [ "$(val client3_connected)" = 0 ]
      # sk_acceptq_is_full is "ack_backlog > max_ack_backlog", so backlog 1 admits two
      q=$(queues_of ss "$lp" 0)
      [ "$q" = "2 1" ]
      q=$(queues_of proc "$lp" 0)
      [ "$q" = "2 0" ]
      # the refused third client keeps retransmitting its SYN
      expect_state ss "$(val client3_port)" "$lp" SYN_SENT
      ;;
    Darwin)
      # measured on macOS (Darwin 27.3.0, 2026-11-28): backlog 1 completes one handshake, not two
      start_helper backlog 1 3
      [ "$(val client1_connected)" = 1 ]
      [ "$(val client2_connected)" = 0 ]
      [ "$(val client3_connected)" = 0 ]
      ;;
    *) false ;;
  esac
}

@test "ss -p and -e tie a socket to its process and inode; lsof does it on macOS" {
  build_helper
  start_helper listen 3
  lp=$(val listen_port)
  case $(uname -s) in
    Linux)
      run_lab_c 'ss -H -tlnp "sport = :$0"' "$lp"
      [ "$status" -eq 0 ]
      printf '%s\n' "$output" | grep -q "users:((\"sockstate\",pid=$HELPER_PID,fd="
      run_lab_c 'ss -H -tlne "sport = :$0"' "$lp"
      [ "$status" -eq 0 ]
      ino=$(printf '%s\n' "$output" | sed -n 's/.*ino:\([0-9][0-9]*\).*/\1/p')
      [ -n "$ino" ]
      links=$(
        for fd in /proc/"$HELPER_PID"/fd/*; do
          readlink "$fd"
        done
      )
      printf '%s\n' "$links" | grep -qx "socket:\[$ino\]"
      ;;
    Darwin)
      run_lab_c 'lsof -nP -a -p "$0" -iTCP -sTCP:LISTEN' "$HELPER_PID"
      [ "$status" -eq 0 ]
      printf '%s\n' "$output" | grep -q "sockstate .*TCP 127.0.0.1:$lp (LISTEN)"
      ;;
    *) false ;;
  esac
}
