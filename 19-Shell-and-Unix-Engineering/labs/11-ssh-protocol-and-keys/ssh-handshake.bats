#!/usr/bin/env bats
# What an OpenSSH client puts on the wire before any encryption: identification line and SSH_MSG_KEXINIT.
# A one-shot C listener (fakesrv.c) plays the server's first bytes and records the client's reply;
# kexinit.sh decodes the capture under the shell under test (RFC 4253 sections 4.2, 6 and 7.1).

setup() {
  load ../lib/lab
  load helpers
  need_openssh ssh
  KEXINIT=$BATS_TEST_DIRNAME/kexinit.sh
  build_fakesrv
  SRV_PID=
}

teardown() {
  if [ -n "${SRV_PID-}" ]; then
    kill "$SRV_PID" 2>/dev/null || true
    wait "$SRV_PID" 2>/dev/null || true
  fi
}

# make_banner N: print "SSH-2.0-" followed by N letters A and CR LF.
make_banner() {
  local filler
  head -c "$1" /dev/zero >"$BATS_TEST_TMPDIR/zeros"
  filler=$(tr '\000' A <"$BATS_TEST_TMPDIR/zeros")
  printf 'SSH-2.0-%s\r\n' "$filler"
}

# serve_and_capture BANNER_FILE|- [SSH-ARG...]: run one client against the listener, then decode the capture.
serve_and_capture() {
  local banner=$1
  shift
  start_fakesrv "$banner"
  ssh_client "$@" 2>"$BATS_TEST_TMPDIR/ssh.err" || true
  stop_fakesrv
  run_lab "$KEXINIT" "$CAP"
}

@test "the client sends its identification line first: RFC 4253 section 4.2, CR LF, at most 255 bytes" {
  serve_and_capture -
  [ "$status" -eq 0 ]
  ident=$(kv ident)
  case $ident in
    SSH-2.0-OpenSSH_*) ;;
    *) false ;;
  esac
  kv_is ident_ends_crlf 1
  kv_num ident_bytes -le 255
  # The software part of the line is the version that ssh -V reports.
  software=${ident#SSH-2.0-}
  version=$(ssh -V 2>&1)
  case $version in
    "$software"*) ;;
    *) false ;;
  esac
}

@test "the client does not wait for the server: with a silent server the capture is exactly the identification line" {
  serve_and_capture -
  [ "$status" -eq 0 ]
  kv_is packet none
  captured=$(wc -c <"$CAP")
  kv_num ident_bytes -eq "$captured"
}

@test "after the server's identification line the client sends one unencrypted SSH_MSG_KEXINIT" {
  printf 'SSH-2.0-fake_1.0\r\n' >"$BATS_TEST_TMPDIR/banner"
  serve_and_capture "$BATS_TEST_TMPDIR/banner"
  [ "$status" -eq 0 ]
  kv_num msg -eq 20
  # RFC 4253 section 6: padding of at least 4 bytes, and 4 + packet_length a multiple of 8 (no cipher yet, no MAC).
  kv_num padding_length -ge 4
  kv_is aligned8 1
  kv_is complete 1
  plen=$(kv packet_length)
  kv_num bytes_after_ident -eq "$((plen + 4))"
  # RFC 4253 section 7.1 trailer: the guess flag is false and the reserved word is zero.
  kv_is first_kex_packet_follows 0
  kv_is reserved 0
  kv_is payload_end_matches 1
}

@test "the proposal lists follow the options given, and ssh appends the ext-info and strict-KEX markers to the kex list" {
  printf 'SSH-2.0-fake_1.0\r\n' >"$BATS_TEST_TMPDIR/banner"
  serve_and_capture "$BATS_TEST_TMPDIR/banner" \
    -o KexAlgorithms=curve25519-sha256 -o HostKeyAlgorithms=ssh-ed25519 \
    -o Ciphers=aes128-ctr -o MACs=hmac-sha2-256
  [ "$status" -eq 0 ]
  kv_is kex_algorithms "curve25519-sha256,ext-info-c,kex-strict-c-v00@openssh.com"
  kv_is server_host_key_algorithms ssh-ed25519
  kv_is encryption_c2s aes128-ctr
  kv_is encryption_s2c aes128-ctr
  kv_is mac_c2s hmac-sha2-256
  kv_is mac_s2c hmac-sha2-256
  # The compression list always starts with none: zlib@openssh.com is only a fallback.
  comp=$(kv compression_c2s)
  case $comp in
    none,*) ;;
    *) false ;;
  esac
  kv_is languages_c2s ""
}

@test "the default kex list ends with the strict-KEX markers and leads with the ML-KEM hybrid from OpenSSH 9.9" {
  printf 'SSH-2.0-fake_1.0\r\n' >"$BATS_TEST_TMPDIR/banner"
  serve_and_capture "$BATS_TEST_TMPDIR/banner"
  [ "$status" -eq 0 ]
  kex=$(kv kex_algorithms)
  case $kex in
    *,ext-info-c,kex-strict-c-v00@openssh.com) ;;
    *) false ;;
  esac
  # RFC 4253 section 7.1: the first name is the guessed one; 9.9 added mlkem768x25519-sha256 in front of curve25519.
  if ssh_at_least 9 9; then
    case $kex in
      mlkem768x25519-sha256,*curve25519-sha256,*) ;;
      *) false ;;
    esac
  else
    case $kex in
      *mlkem768x25519-sha256*) false ;;
      *) ;;
    esac
  fi
}

@test "server lines before the identification line are skipped (RFC 4253 section 4.2)" {
  printf 'hello from a tcp wrapper\r\nSSH-2.0-fake_1.0\r\n' >"$BATS_TEST_TMPDIR/banner"
  serve_and_capture "$BATS_TEST_TMPDIR/banner"
  [ "$status" -eq 0 ]
  kv_num msg -eq 20
}

@test "OpenSSH accepts a bare LF terminator and the 1.99 compatibility version" {
  printf 'SSH-2.0-fake_1.0\n' >"$BATS_TEST_TMPDIR/banner"
  serve_and_capture "$BATS_TEST_TMPDIR/banner"
  [ "$status" -eq 0 ]
  kv_num msg -eq 20
  printf 'SSH-1.99-old_server\r\n' >"$BATS_TEST_TMPDIR/banner"
  serve_and_capture "$BATS_TEST_TMPDIR/banner"
  [ "$status" -eq 0 ]
  kv_num msg -eq 20
}

@test "protocol 1.5 is refused before any KEXINIT is sent" {
  printf 'SSH-1.5-ancient\r\n' >"$BATS_TEST_TMPDIR/banner"
  serve_and_capture "$BATS_TEST_TMPDIR/banner"
  [ "$status" -eq 0 ]
  kv_is packet none
  grep -q 'Protocol major versions differ' "$BATS_TEST_TMPDIR/ssh.err"
}

@test "an identification line over 8192 bytes is refused, one of 8000 bytes (over the RFC 255) is accepted" {
  # RFC 4253 section 4.2 says 255 characters; OpenSSH SSH_MAX_BANNER_LEN is 8192 (ssh.h).
  make_banner 8000 >"$BATS_TEST_TMPDIR/banner8000"
  serve_and_capture "$BATS_TEST_TMPDIR/banner8000"
  [ "$status" -eq 0 ]
  kv_num msg -eq 20
  make_banner 9000 >"$BATS_TEST_TMPDIR/banner9000"
  serve_and_capture "$BATS_TEST_TMPDIR/banner9000"
  [ "$status" -eq 0 ]
  kv_is packet none
  grep -q "invalid format" "$BATS_TEST_TMPDIR/ssh.err"
}
