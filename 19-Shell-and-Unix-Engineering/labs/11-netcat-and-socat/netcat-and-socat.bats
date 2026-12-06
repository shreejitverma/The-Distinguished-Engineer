#!/usr/bin/env bats
# Lab 11: netcat and socat. Half-close, EOF, listeners, and /dev/tcp, proved on loopback.
# shellcheck disable=SC2016,SC2030,SC2031 # code strings belong to the shell under test; bats runs @test bodies as functions
# NC and SOCAT name the commands under test (defaults nc and socat); a missing socat fails the test.
# The Debian matrix image ships no netcat at all, so there each nc test asserts how ncx.sh reports the absence.

bats_require_minimum_version 1.5.0

setup() {
  load ../lib/lab
  NCX="$BATS_TEST_DIRNAME/ncx.sh"
  SP="$BATS_TEST_TMPDIR/sockprobe"
  PEER_OUT="$BATS_TEST_TMPDIR/peer.out"
  PAYLOAD="$BATS_TEST_TMPDIR/payload"
  SOCAT=${SOCAT:-socat}
  BG_PIDS=""
  printf abcde >"$PAYLOAD"
  "${CC:-cc}" -Wall -Wextra -Werror -O1 -o "$SP" "$BATS_TEST_DIRNAME/sockprobe.c"
}

teardown() {
  local pid
  for pid in $BG_PIDS; do
    { kill "$pid" && wait "$pid"; } 2>/dev/null || true
  done
}

have_nc() {
  command -v "${NC:-nc}" >/dev/null 2>&1
}

# assert_nc_absent: with no nc installed, flavor says none and every mode that drives nc exits 127.
assert_nc_absent() {
  run_lab "$NCX" flavor
  [ "$status" -eq 0 ]
  [ "$output" = none ]
  local mode
  # run_lab without bats's warning about 127: "-127" tells run that this status is the expected one
  lab_shell_words
  for mode in "send 1 1" "send-plain 1 1" "listen 1"; do
    # shellcheck disable=SC2086 # the mode string is split into its words on purpose
    run -127 "${LAB_SHELL_WORDS[@]}" "$NCX" $mode
    [ "$output" = "ncx.sh: ${NC:-nc} not found" ]
  done
  run -127 "${LAB_SHELL_WORDS[@]}" -c '"${NC:-nc}" -z 127.0.0.1 1'
}

need_socat() {
  command -v "$SOCAT" >/dev/null 2>&1 || {
    echo "socat is not installed" >&2
    return 1
  }
}

# socat_at_least A B C D: succeed when the socat under test is release A.B.C.D or newer (`socat -V`
# prints "socat version 1.8.0.0 on ..." on its second line).
socat_at_least() {
  local banner v want=0 have=0 part
  banner=$("$SOCAT" -V 2>/dev/null) || return 1
  v=${banner#*socat version }
  v=${v%% *}
  for part in 1 2 3 4; do
    have=$((have * 1000 + ${v%%.*}))
    case $v in
      *.*) v=${v#*.} ;;
      *) v=0 ;;
    esac
  done
  for part in "$@"; do
    want=$((want * 1000 + part))
  done
  [ "$have" -ge "$want" ]
}

# start_peer MODE [WINDOW_MS]: run sockprobe MODE in the background; set PORT and PEER_PID.
start_peer() {
  : >"$BATS_TEST_TMPDIR/port"
  "$SP" "$1" "$BATS_TEST_TMPDIR/port" ${2:+"$2"} >"$PEER_OUT" 2>&1 &
  PEER_PID=$!
  BG_PIDS="$BG_PIDS $PEER_PID"
  lab_poll 5 grep -q '^[0-9][0-9]*$' "$BATS_TEST_TMPDIR/port"
  PORT=$(cat "$BATS_TEST_TMPDIR/port")
}

# bg_lab CMD [ARG...]: run CMD in the background under the shell under test, output to bg.out.
bg_lab() {
  lab_shell_words
  "${LAB_SHELL_WORDS[@]}" "$@" >"$BATS_TEST_TMPDIR/bg.out" 2>&1 </dev/null &
  BG_PID=$!
  BG_PIDS="$BG_PIDS $BG_PID"
}

# assert_peer TEXT: the one line sockprobe printed must equal TEXT.
assert_peer() {
  local got
  got=$(cat "$PEER_OUT")
  [ "$got" = "$1" ]
}

not_running() {
  ! kill -0 "$1" 2>/dev/null
}

# client_when_ready PORT DATA: retry a sockprobe client until the listener accepts; print its reply.
client_when_ready() {
  local tries=50 out
  until out=$("$SP" client "$1" shutdown 1500 "$2" 2>/dev/null); do
    tries=$((tries - 1))
    [ "$tries" -gt 0 ] || return 1
    sleep 0.1
  done
  printf '%s\n' "$out"
}

@test "sockprobe: shutdown(SHUT_WR) is what delivers EOF to the peer" {
  start_peer serve-eof 2000
  run_lab_c '"$1" client "$2" shutdown 3000 abcde' sh "$SP" "$PORT"
  [ "$status" -eq 0 ]
  [ "$output" = "client: reply=got 5" ]
  wait "$PEER_PID"
  assert_peer "peer: EOF after 5 bytes"
}

@test "sockprobe: with no shutdown the peer sees no EOF while the socket stays open" {
  start_peer serve-eof 2000
  run_lab_c '"$1" client "$2" keep 3000 abcde' sh "$SP" "$PORT"
  [ "$status" -eq 0 ]
  [ "$output" = "client: no reply" ]
  wait "$PEER_PID"
  assert_peer "peer: no EOF after 5 bytes"
}

@test "ncx.sh flavor names one of the known netcat implementations" {
  if ! have_nc; then
    assert_nc_absent
    return
  fi
  run_lab "$NCX" flavor
  [ "$status" -eq 0 ]
  case $output in
    apple | openbsd | ncat | busybox | traditional) ;;
    *) false ;;
  esac
}

@test "ncx.sh with no mode prints usage and exits 64" {
  run_lab "$NCX"
  [ "$status" -eq 64 ]
  [[ $output == "usage: ncx.sh flavor | send PORT SECS | send-plain PORT SECS | listen PORT" ]]
}

@test "nc send: stdin EOF reaches the peer as a FIN and the reply comes back" {
  if ! have_nc; then
    assert_nc_absent
    return
  fi
  start_peer serve-eof 2500
  run_lab "$NCX" send "$PORT" 3 <"$PAYLOAD"
  [ "$status" -eq 0 ]
  [ "$output" = "got 5" ]
  wait "$PEER_PID"
  assert_peer "peer: EOF after 5 bytes"
}

@test "nc send-plain: whether stdin EOF half-closes by default depends on the flavor" {
  if ! have_nc; then
    assert_nc_absent
    return
  fi
  start_peer serve-eof 2000
  run_lab "$NCX" send-plain "$PORT" 4 <"$PAYLOAD"
  local send_output=$output
  wait "$PEER_PID"
  run_lab "$NCX" flavor
  case $output in
    apple | ncat | busybox)
      [ "$send_output" = "got 5" ]
      assert_peer "peer: EOF after 5 bytes"
      ;;
    openbsd | traditional)
      [ -z "$send_output" ]
      assert_peer "peer: no EOF after 5 bytes"
      ;;
    *) false ;;
  esac
}

@test "nc -z: an open port succeeds and a closed port fails" {
  if ! have_nc; then
    assert_nc_absent
    return
  fi
  start_peer serve-banner
  run_lab_c '"${NC:-nc}" -z 127.0.0.1 "$1"' sh "$PORT"
  [ "$status" -eq 0 ]
  wait "$PEER_PID"
  run_lab_c '"${NC:-nc}" -z 127.0.0.1 "$1"' sh "$PORT"
  [ "$status" -ne 0 ]
}

@test "nc listen: one connection is copied to stdout and the listener then exits" {
  if ! have_nc; then
    assert_nc_absent
    return
  fi
  PORT=$("$SP" free-port)
  bg_lab "$NCX" listen "$PORT"
  client_when_ready "$PORT" abcde
  lab_poll 5 not_running "$BG_PID"
  received=$(cat "$BATS_TEST_TMPDIR/bg.out")
  [ "$received" = abcde ]
}

@test "socat: stdin EOF becomes shutdown(SHUT_WR) and the reply comes back" {
  need_socat
  start_peer serve-eof 2500
  run_lab_c '"$1" -t 3 - TCP:127.0.0.1:"$2" <"$3"' sh "$SOCAT" "$PORT" "$PAYLOAD"
  [ "$status" -eq 0 ]
  [ "$output" = "got 5" ]
  wait "$PEER_PID"
  assert_peer "peer: EOF after 5 bytes"
}

@test "socat shut-none: the peer is told nothing and the reply is lost" {
  need_socat
  start_peer serve-eof 2000
  run_lab_c '"$1" -t 4 - TCP:127.0.0.1:"$2",shut-none <"$3"' sh "$SOCAT" "$PORT" "$PAYLOAD"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  wait "$PEER_PID"
  assert_peer "peer: no EOF after 5 bytes"
}

@test "socat -u: unidirectional mode sends the data and never reads the reply" {
  need_socat
  start_peer serve-eof 2500
  run_lab_c '"$1" -u -t 3 - TCP:127.0.0.1:"$2" <"$3"' sh "$SOCAT" "$PORT" "$PAYLOAD"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  wait "$PEER_PID"
  assert_peer "peer: EOF after 5 bytes"
}

@test "socat TCP-LISTEN with fork serves two consecutive clients" {
  need_socat
  PORT=$("$SP" free-port)
  bg_lab -c 'exec "$1" TCP-LISTEN:"$2",bind=127.0.0.1,reuseaddr,fork EXEC:/bin/cat' sh "$SOCAT" "$PORT"
  run client_when_ready "$PORT" first
  [ "$output" = "client: reply=first" ]
  run client_when_ready "$PORT" second
  [ "$output" = "client: reply=second" ]
  kill -0 "$BG_PID"
}

@test "socat TCP-LISTEN without fork accepts one connection and then exits" {
  need_socat
  PORT=$("$SP" free-port)
  bg_lab -c 'exec "$1" TCP-LISTEN:"$2",bind=127.0.0.1,reuseaddr EXEC:/bin/cat' sh "$SOCAT" "$PORT"
  run client_when_ready "$PORT" first
  [ "$output" = "client: reply=first" ]
  lab_poll 5 not_running "$BG_PID"
  run_lab_c '"$1" client "$2" shutdown 1000 second' sh "$SP" "$PORT"
  [ "$status" -ne 0 ]
}

@test "socat exits 0 after a clean EOF and 1 when the connection is refused" {
  need_socat
  start_peer serve-eof 2500
  run_lab_c '"$1" -t 3 - TCP:127.0.0.1:"$2" <"$3"' sh "$SOCAT" "$PORT" "$PAYLOAD"
  [ "$status" -eq 0 ]
  wait "$PEER_PID"
  run_lab_c '"$1" - TCP:127.0.0.1:"$2" </dev/null 2>/dev/null' sh "$SOCAT" "$PORT"
  [ "$status" -eq 1 ]
}

@test "socat -d -d logs notice lines with the letter N and the failure with E" {
  need_socat
  PORT=$("$SP" free-port)
  run_lab_c '"$1" -d -d - TCP:127.0.0.1:"$2" </dev/null 2>&1' sh "$SOCAT" "$PORT"
  [ "$status" -eq 1 ]
  if socat_at_least 1 8 0 3; then
    # 1.8.0.3 reworked the ipapp client addresses (CHANGES): the notice names host and port as given.
    [[ $output == *" N opening connection to 127.0.0.1:$PORT"* ]]
    [[ $output == *" E TCP:127.0.0.1:$PORT: Connection refused"* ]]
  else
    # Before it both lines print the resolved sockaddr: "AF=2 127.0.0.1:PORT", with "LEN=16 " in front
    # where struct sockaddr has sa_len (the BSDs), and the error is the failed connect(2) call itself.
    [[ $output =~ " N opening connection to "(LEN=16 )?"AF=2 127.0.0.1:$PORT"$'\n' ]]
    [[ $output =~ " E connect("[0-9]+", "(LEN=16 )?"AF=2 127.0.0.1:$PORT, 16): Connection refused" ]]
  fi
  [[ $output == *" N exit(1)"* ]]
}

@test "redirection to /dev/tcp is a shell extension that most families lack" {
  start_peer serve-banner
  run_lab_c 'exec 3<>/dev/tcp/127.0.0.1/"$1" && read -r line <&3 && printf "%s\n" "$line"' sh "$PORT"
  case $(lab_shell_family) in
    bash | ksh93 | yash)
      [ "$status" -eq 0 ]
      [ "$output" = hello ]
      ;;
    zsh | zsh-sh | busybox | posh | mksh | dash)
      [ "$status" -ne 0 ]
      [[ $output != *hello* ]]
      ;;
    *) false ;;
  esac
}

@test "a duplicated /dev/tcp descriptor keeps the socket open, so the shell cannot half-close" {
  start_peer serve-eof 2000
  run_lab_c 'exec 3<>/dev/tcp/127.0.0.1/"$1" && printf abcde >&3 && exec 4<&3 3>&- && { read -r line <&4 && echo "reply=$line" || echo no-reply; }' sh "$PORT"
  case $(lab_shell_family) in
    bash | ksh93 | yash)
      [ "$status" -eq 0 ]
      [ "$output" = no-reply ]
      wait "$PEER_PID"
      assert_peer "peer: no EOF after 5 bytes"
      ;;
    zsh | zsh-sh | busybox | posh | mksh | dash)
      [ "$status" -ne 0 ]
      [[ $output != *reply* ]]
      ;;
    *) false ;;
  esac
}
