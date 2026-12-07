#!/usr/bin/env bats
# shellcheck disable=SC2016 # single-quoted code is expanded by the shell under test
# Tests for openssl s_client against local servers: exit statuses, what is and is not verified,
# SNI, ALPN, alerts, TLS 1.3 client-certificate timing, stdin handling, resumption, and STARTTLS.
# Every server and client runs on 127.0.0.1 inside BATS_TEST_TMPDIR; tlslab.sh runs under the
# shell under test (LAB_SHELL), and OpenSSL 3.x or 4.x is found by tlslab.sh (OPENSSL overrides).

setup() {
  load ../lib/lab
  LAB="$BATS_TEST_DIRNAME/tlslab.sh"
  DIR="$BATS_TEST_TMPDIR/w"
  run_lab "$LAB" build "$DIR"
  [ "$status" -eq 0 ]
  run_lab "$LAB" pki "$DIR"
  [ "$status" -eq 0 ]
  run_lab "$LAB" openssl-version
  [ "$status" -eq 0 ]
  OSSL_VERSION=$output
}

teardown() {
  local pidfile pid
  for pidfile in "$DIR"/*.pid; do
    [ -e "$pidfile" ] || continue
    read -r pid <"$pidfile"
    kill "$pid" 2>/dev/null || true
  done
}

# serve NAME [S_SERVER_ARG...]: start an s_server, set PORT.
serve() {
  local name=$1
  shift
  run_lab "$LAB" serve "$DIR" "$name" "$@"
  [ "$status" -eq 0 ]
  PORT=$output
}

# serve_tcp NAME MODE: start a plain-text banner server (smtp or plain), set PORT.
serve_tcp() {
  run_lab "$LAB" serve-tcp "$DIR" "$1" "$2"
  [ "$status" -eq 0 ]
  PORT=$output
}

# count_certs: set count to the number of PEM certificates in $output.
count_certs() {
  count=$(printf '%s\n' "$output" | grep -c 'BEGIN CERTIFICATE')
}

# probe [S_CLIENT_ARG...]: run s_client against PORT; $status and $output are s_client's.
probe() {
  run_lab "$LAB" probe "$DIR" "$PORT" "$@"
}

# has REGEX: succeed when some line of $output matches the extended regex; lacks is its negation.
has() {
  printf '%s\n' "$output" | grep -Eq -- "$1"
}

lacks() {
  ! has "$1"
}

@test "verification errors keep exit status 0 unless -verify_return_error is given" {
  serve a -naccept 2 -www
  probe
  [ "$status" -eq 0 ]
  has '^Verify return code: (20|21) '
  has '^DONE$'
  probe -verify_return_error
  [ "$status" -eq 1 ]
  has 'certificate verify failed'
  has 'no peer certificate available'
}

@test "the lab CA as -CAfile makes verification succeed, and the chain printed is the server's" {
  serve a -naccept 1 -www
  probe -CAfile "$DIR/ca.pem" -verify_return_error
  [ "$status" -eq 0 ]
  has '^Verify return code: 0 \(ok\)'
  has 'CN ?= ?app\.lab\.test'
  has 'CN ?= ?Lab Root CA'
}

@test "s_client does not check the hostname unless -verify_hostname or -verify_ip is given" {
  serve a -naccept 6 -www
  # The name asked for (other.test) is not in the certificate, and nothing complains.
  probe -CAfile "$DIR/ca.pem" -servername other.test -verify_return_error
  [ "$status" -eq 0 ]
  has '^Verify return code: 0 \(ok\)'
  probe -CAfile "$DIR/ca.pem" -verify_hostname other.test -verify_return_error
  [ "$status" -eq 1 ]
  has '^Verification error: hostname mismatch$'
  probe -CAfile "$DIR/ca.pem" -verify_hostname app.lab.test -verify_return_error
  [ "$status" -eq 0 ]
  probe -CAfile "$DIR/ca.pem" -verify_ip 127.0.0.2 -verify_return_error
  [ "$status" -eq 1 ]
  has '^Verification error: IP address mismatch$'
  probe -CAfile "$DIR/ca.pem" -verify_ip 127.0.0.1 -verify_return_error
  [ "$status" -eq 0 ]
}

@test "-attime moves the verification clock: far future is expired, 1970 is not yet valid" {
  serve a -naccept 3 -www
  probe -CAfile "$DIR/ca.pem" -attime 4102444800 -verify_return_error
  [ "$status" -eq 1 ]
  has '^Verify return code: 10 \(certificate has expired\)'
  probe -CAfile "$DIR/ca.pem" -attime 1 -verify_return_error
  [ "$status" -eq 1 ]
  # OpenSSL 4.1.0 appends "or the system clock is incorrect" to the text of code 9, so match the number.
  has '^Verify return code: 9 \(certificate is not yet valid'
  probe -CAfile "$DIR/ca.pem" -verify_return_error
  [ "$status" -eq 0 ]
}

@test "SNI selects the certificate, and an unknown name falls back to the default one" {
  # s_server -servername NAME -cert2 F: a ClientHello naming NAME gets F, anything else gets -cert.
  serve a -naccept 4 -www -servername other.lab.test -cert2 "$DIR/other.pem" -key2 "$DIR/other.key"
  probe -CAfile "$DIR/ca.pem" -servername other.lab.test
  has 'CN ?= ?other\.lab\.test'
  probe -CAfile "$DIR/ca.pem" -servername unknown.test
  has 'CN ?= ?app\.lab\.test'
  probe -CAfile "$DIR/ca.pem" -noservername
  has 'CN ?= ?app\.lab\.test'
}

@test "-servername_fatal turns an unknown SNI name into alert 112" {
  serve a -naccept 1 -www -servername other.lab.test -cert2 "$DIR/other.pem" -key2 "$DIR/other.key" -servername_fatal
  probe -CAfile "$DIR/ca.pem" -servername unknown.test
  [ "$status" -eq 1 ]
  has 'SSL alert number 112$'
  has 'unrecognized name'
}

@test "the ClientHello carries server_name for -servername but none for an IP or a one-label host" {
  serve a -naccept 4 -www
  probe -CAfile "$DIR/ca.pem" -servername app.lab.test -trace
  has 'extension_type=server_name\(0\)'
  probe -CAfile "$DIR/ca.pem" -trace
  lacks 'extension_type=server_name'
  TLS_PROBE_HOST=localhost
  export TLS_PROBE_HOST
  probe -4 -CAfile "$DIR/ca.pem" -trace
  unset TLS_PROBE_HOST
  has '^CONNECTED'
  lacks 'extension_type=server_name'
}

@test "a server that sends only the leaf fails verification with 20 then 21; -cert_chain fixes it" {
  CERT=leaf2
  export CERT
  serve bare -naccept 2 -www
  probe -CAfile "$DIR/ca.pem" -showcerts
  has 'verify error:num=20:unable to get local issuer certificate'
  has '^Verify return code: 21 '
  count_certs
  [ "$count" -eq 1 ]
  serve full -naccept 2 -www -cert_chain "$DIR/int.pem"
  probe -CAfile "$DIR/ca.pem" -showcerts
  unset CERT
  has '^Verify return code: 0 \(ok\)'
  count_certs
  [ "$count" -eq 2 ]
}

@test "ALPN: a shared protocol is selected, and no overlap is alert 120" {
  # 0A000460 packs ERR_LIB_SSL with reason 1120, the received alert 120. The text for it is in the error
  # table only from OpenSSL 3.0.16 and 3.4.0 (include/openssl/sslerr.h); an older library such as
  # Ubuntu 24.04's 3.0.13 prints the bare "reason(1120)". errstr asks the library the lab runs.
  run_lab "$LAB" errstr 0A000460
  [ "$status" -eq 0 ]
  alert120=$output
  serve a -naccept 3 -www -alpn h2,http/1.1
  probe -CAfile "$DIR/ca.pem" -alpn http/1.1
  has '^ALPN protocol: http/1.1$'
  probe -CAfile "$DIR/ca.pem" -alpn foo
  [ "$status" -eq 1 ]
  has 'SSL alert number 120$'
  case $alert120 in
    *"no application protocol"*) has 'no application protocol' ;;
    *"reason(1120)"*) has 'reason\(1120\)' ;;
    *) false ;;
  esac
  probe -CAfile "$DIR/ca.pem"
  has '^No ALPN negotiated$'
}

@test "protocol and cipher mismatches surface as alert 70 and alert 40" {
  serve v12 -naccept 1 -www -tls1_2
  probe -CAfile "$DIR/ca.pem" -tls1_3
  [ "$status" -eq 1 ]
  has 'SSL alert number 70$'
  serve v13 -naccept 1 -www -tls1_3
  probe -CAfile "$DIR/ca.pem" -tls1_2
  [ "$status" -eq 1 ]
  has 'SSL alert number 70$'
  serve cs -naccept 1 -www -tls1_2 -cipher ECDHE-ECDSA-AES128-GCM-SHA256
  probe -CAfile "$DIR/ca.pem" -tls1_2 -cipher ECDHE-ECDSA-AES256-GCM-SHA384
  [ "$status" -eq 1 ]
  has 'SSL alert number 40$'
}

@test "TLS 1.3 reports a missing client certificate after the handshake; a short run races the alert" {
  serve a -naccept 4 -www -Verify 1 -CAfile "$DIR/ca.pem"
  # Stdin ends at once, so s_client leaves while the alert is in flight: usually exit 0 with no alert
  # (22 of 25 runs measured by hand), sometimes exit 1 with alert 116.
  # Only the coherence of the two outcomes is deterministic, so that is what is asserted.
  probe -CAfile "$DIR/ca.pem"
  has '^Acceptable client certificate CA names$'
  case $status in
    0) lacks 'alert number 116' ;;
    1) has 'SSL alert number 116$' ;;
    *) false ;;
  esac
  HOLD=2
  export HOLD
  probe -CAfile "$DIR/ca.pem" -tls1_3
  [ "$status" -eq 1 ]
  has 'SSL alert number 116$'
  has 'certificate required'
  probe -CAfile "$DIR/ca.pem" -tls1_3 -cert "$DIR/client.pem" -key "$DIR/client.key"
  unset HOLD
  [ "$status" -eq 0 ]
  lacks 'alert number'
}

@test "TLS 1.2 rejects a missing client certificate during the handshake with alert 40" {
  serve a -naccept 1 -www -Verify 1 -CAfile "$DIR/ca.pem"
  probe -CAfile "$DIR/ca.pem" -tls1_2
  [ "$status" -eq 1 ]
  has 'SSL alert number 40$'
}

@test "a leading Q on stdin is an s_client command and is not sent; -nocommands sends it" {
  serve a -naccept 2 -rev
  HOLD=2
  INPUT='QUIT\r\n'
  export HOLD INPUT
  probe -CAfile "$DIR/ca.pem"
  lacks 'TIUQ'
  has '^DONE$'
  probe -CAfile "$DIR/ca.pem" -nocommands
  unset HOLD INPUT
  # s_server -rev answers with the reversed line, which proves the bytes crossed the TLS session.
  has 'TIUQ'
}

@test "a leading R on stdin starts a renegotiation that TLS 1.3 refuses" {
  serve a -naccept 1 -www
  HOLD=2
  INPUT='Rx\n'
  export HOLD INPUT
  probe -CAfile "$DIR/ca.pem" -tls1_3
  unset HOLD INPUT
  has '^RENEGOTIATING$'
  case $OSSL_VERSION in
    # Before 3.2 s_client ignores what SSL_renegotiate returns: the refusal reaches the output only
    # through the error queue (apps/s_client.c, 3.0.13), and the session goes on.
    3.[01].*)
      has 'can_renegotiate:wrong ssl version'
      lacks '^ERROR$'
      ;;
    # 3.2 moved the stdin commands into a processor that prints ERROR and shuts down on failure.
    3.* | 4.*) has '^ERROR$' ;;
    *) false ;;
  esac
}

@test "-sess_out saves a TLS 1.3 session only from a ticket that arrives before s_client leaves, a TLS 1.2 one at once" {
  serve a -naccept 8 -www
  # With stdin already at EOF, s_client's loop serves the socket before stdin only when the server's
  # NewSessionTicket is already readable, so whether a TLS 1.3 session is saved is a race: the file
  # exists exactly when the ticket was processed (macOS loses the race, the Linux images win it).
  probe -CAfile "$DIR/ca.pem" -tls1_3 -sess_out "$DIR/s13.pem"
  if has '^Post-Handshake New Session Ticket arrived:$'; then
    grep -q 'BEGIN SSL SESSION PARAMETERS' "$DIR/s13.pem"
  else
    [ ! -e "$DIR/s13.pem" ]
  fi
  rm -f "$DIR/s13.pem"
  probe -CAfile "$DIR/ca.pem" -tls1_2 -sess_out "$DIR/s12.pem"
  grep -q 'BEGIN SSL SESSION PARAMETERS' "$DIR/s12.pem"
  probe -CAfile "$DIR/ca.pem" -tls1_2 -sess_in "$DIR/s12.pem"
  has '^Reused, TLSv1\.2, Cipher is '
  HOLD=2
  export HOLD
  probe -CAfile "$DIR/ca.pem" -tls1_3 -sess_out "$DIR/s13.pem"
  grep -q 'BEGIN SSL SESSION PARAMETERS' "$DIR/s13.pem"
  probe -CAfile "$DIR/ca.pem" -tls1_3 -sess_in "$DIR/s13.pem"
  has '^Reused, TLSv1\.3, Cipher is '
  # A server that issues no tickets leaves nothing to save, however long stdin stays open.
  serve b -naccept 1 -www -num_tickets 0
  probe -CAfile "$DIR/ca.pem" -tls1_3 -sess_out "$DIR/none.pem"
  unset HOLD
  lacks 'New Session Ticket'
  [ ! -e "$DIR/none.pem" ]
}

@test "-keylogfile writes the TLS 1.3 traffic secrets that Wireshark needs" {
  serve a -naccept 1 -www
  HOLD=2
  export HOLD
  probe -CAfile "$DIR/ca.pem" -tls1_3 -keylogfile "$DIR/keys.log"
  unset HOLD
  [ "$status" -eq 0 ]
  grep -Eq '^CLIENT_HANDSHAKE_TRAFFIC_SECRET [0-9a-f]{64} [0-9a-f]+$' "$DIR/keys.log"
  grep -Eq '^SERVER_TRAFFIC_SECRET_0 [0-9a-f]{64} [0-9a-f]+$' "$DIR/keys.log"
}

@test "the default ClientHello carries a hybrid post-quantum key share from OpenSSL 3.5 on" {
  serve a -naccept 2 -www
  probe -CAfile "$DIR/ca.pem" -msg
  hello=$(printf '%s\n' "$output" | sed -n 's/^>>> .*Handshake \[length \([0-9a-f]*\)\], ClientHello.*/\1/p')
  [ -n "$hello" ]
  default_len=$((0x$hello))
  probe -CAfile "$DIR/ca.pem" -msg -groups X25519
  hello=$(printf '%s\n' "$output" | sed -n 's/^>>> .*Handshake \[length \([0-9a-f]*\)\], ClientHello.*/\1/p')
  [ -n "$hello" ]
  x25519_len=$((0x$hello))
  [ "$x25519_len" -lt 512 ]
  case $OSSL_VERSION in
    3.[0-4].*) [ "$default_len" -lt 512 ] ;;
    3.* | 4.*) [ "$default_len" -gt 1200 ] ;;
    *) false ;;
  esac
}

@test "-starttls smtp speaks EHLO and STARTTLS in clear text before the ClientHello" {
  serve_tcp smtp smtp
  probe -starttls smtp -name client.lab.test -CAfile "$DIR/ca.pem"
  [ "$status" -ne 0 ]
  # The server never speaks TLS, so the handshake after "220 Ready" fails; the log shows the wire.
  grep -q '^EHLO client.lab.test' "$DIR/smtp.log"
  grep -q '^STARTTLS' "$DIR/smtp.log"
  # The first byte after the SMTP lines is a TLS handshake record: content type 22 (0x16).
  run od -An -tx1 "$DIR/smtp.log"
  [ "$status" -eq 0 ]
  wire=$(tr -d ' \n' <<<"$output")
  case $wire in
    *5354415254544c530d0a16*) ;;
    *) false ;;
  esac
}

@test "TLS spoken to a plain-text server fails with 'wrong version number'" {
  serve_tcp plain plain
  probe -CAfile "$DIR/ca.pem"
  [ "$status" -eq 1 ]
  has 'wrong version number'
}

@test "expires-within and split-chain turn s_client output into exit statuses and files" {
  serve a -naccept 3 -www
  run_lab "$LAB" expires-within "$DIR" "$PORT" 3600
  [ "$status" -eq 0 ]
  run_lab "$LAB" expires-within "$DIR" "$PORT" 1296000
  [ "$status" -eq 1 ]
  has 'Certificate will expire'
  CERT=leaf2
  export CERT
  serve full -naccept 1 -www -cert_chain "$DIR/int.pem"
  unset CERT
  run_lab "$LAB" split-chain "$DIR" "$PORT" "$DIR/chain"
  [ "$status" -eq 0 ]
  [ "$output" = 2 ]
  run_lab "$LAB" openssl-path
  [ "$status" -eq 0 ]
  run "$output" x509 -in "$DIR/chain/cert-1.pem" -noout -subject
  [ "$status" -eq 0 ]
  has 'Lab Int CA'
}

@test "expires-within exits 3, not 1, when no server answers" {
  run_lab "$LAB" expires-within "$DIR" 1 3600
  [ "$status" -eq 3 ]
}

@test "zsh predefines HOST, so \${HOST:-default} never falls back and tlslab.sh names its override TLS_PROBE_HOST" {
  unset HOST
  run_lab_c 'printf "%s\n" "${HOST-unset}"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh | zsh-sh)
      [ "$output" != unset ]
      [ -n "$output" ]
      ;;
    bash | dash | busybox | mksh | ksh93 | yash | posh) [ "$output" = unset ] ;;
    *) false ;;
  esac
}
