#!/usr/bin/env bats
# Tests for HTTP retries, connection timeouts, silent failure prevention,
# and pipe truncation hazards with curl.

# The server is compiled once per file into BATS_FILE_TMPDIR: the lab directory may be read-only
# (the matrix mounts it so), and a binary left there would be the wrong architecture elsewhere.
setup_file() {
  "${CC:-cc}" -O2 -Wall -Wextra -Werror "$BATS_TEST_DIRNAME/mini_httpd.c" -o "$BATS_FILE_TMPDIR/mini_httpd"
}

setup() {
  load ../lib/lab
  # Every test named "curl ..." drives curl: where curl is absent (the matrix images do not install
  # it yet) each of them is reported as skipped with the reason, never as a pass.
  case $BATS_TEST_DESCRIPTION in
    curl*) command -v curl >/dev/null 2>&1 || skip "curl is not installed here" ;;
    *) ;; # the shell matrix test needs no curl
  esac
  PROBE="$BATS_TEST_DIRNAME/http_retry_probe.sh"
  SERVER_BIN="$BATS_FILE_TMPDIR/mini_httpd"
  # the probe's mktemp files stay inside this test's directory
  export TMPDIR="$BATS_TEST_TMPDIR"
}

teardown() {
  if [ -n "${server_pid-}" ]; then
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
}

# curl_at_least MAJOR MINOR: succeed when the curl on PATH is that release or newer ("curl 8.5.0 (...)").
curl_at_least() {
  local v major minor
  v=$(curl --version)
  v=${v#curl }
  v=${v%% *}
  major=${v%%.*}
  minor=${v#*.}
  minor=${minor%%.*}
  [ "$major" -gt "$1" ] || { [ "$major" -eq "$1" ] && [ "$minor" -ge "$2" ]; }
}

# Helper to find an unused port by binding to 0 and immediately closing
find_unused_port() {
  "$SERVER_BIN" hang "$BATS_TEST_TMPDIR/probe_port.txt" 0 >/dev/null 2>&1 || true
  cat "$BATS_TEST_TMPDIR/probe_port.txt"
}

@test "curl retry: connection refused does not retry by default" {
  unused_port=$(find_unused_port)
  run_lab "$PROBE" connrefused-default "$unused_port"
  [ "$status" -eq 0 ]
  [ "$output" = "status:7 retries:0" ]
}

@test "curl retry: connection refused retries when --retry-connrefused is passed" {
  unused_port=$(find_unused_port)
  run_lab "$PROBE" connrefused-retry "$unused_port"
  [ "$status" -eq 0 ]
  [ "$output" = "status:7 retries:2" ]
}

@test "curl retry: transient HTTP 503 is retried until 200 OK" {
  port_file="$BATS_TEST_TMPDIR/port_503.txt"
  "$SERVER_BIN" 503_then_200 "$port_file" 3 >/dev/null 2>&1 &
  server_pid=$!
  lab_poll 5 test -s "$port_file"
  port=$(cat "$port_file")

  run_lab "$PROBE" transient-503 "$port"
  [ "$status" -eq 0 ]
  [ "$output" = "status:0 body:200 OK RES" ]
  wait "$server_pid" 2>/dev/null || true
}

@test "curl retry: HTTP 500 without -f exits 0 silently" {
  port_file="$BATS_TEST_TMPDIR/port_500_silent.txt"
  "$SERVER_BIN" always_500 "$port_file" 2 >/dev/null 2>&1 &
  server_pid=$!
  lab_poll 5 test -s "$port_file"
  port=$(cat "$port_file")

  run_lab "$PROBE" fail-silent "$port"
  [ "$status" -eq 0 ]
  [ "$output" = "status:0 retries:1" ]
  wait "$server_pid" 2>/dev/null || true

  # The same exchange with -o /dev/null: the retry must discard the first body, and before 8.14.0
  # curl does that with ftruncate(2) on any output, which /dev/null refuses (RELEASE-NOTES 8.14.0).
  port_file="$BATS_TEST_TMPDIR/port_500_devnull.txt"
  "$SERVER_BIN" always_500 "$port_file" 2 >/dev/null 2>&1 &
  server_pid=$!
  lab_poll 5 test -s "$port_file"
  port=$(cat "$port_file")
  run_lab "$PROBE" fail-devnull "$port"
  [ "$status" -eq 0 ]
  if curl_at_least 8 14; then
    [ "$output" = "status:0" ]
    wait "$server_pid" 2>/dev/null || true
  else
    [ "$output" = "status:23" ] # CURLE_WRITE_ERROR: "Failed to truncate file"
    # curl gave up before its retry request, so the server still waits for a second client.
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
}

@test "curl retry: HTTP 500 with -f exits 22 (CURLE_HTTP_RETURNED_ERROR)" {
  port_file="$BATS_TEST_TMPDIR/port_500_explicit.txt"
  "$SERVER_BIN" always_500 "$port_file" 2 >/dev/null 2>&1 &
  server_pid=$!
  lab_poll 5 test -s "$port_file"
  port=$(cat "$port_file")

  run_lab "$PROBE" fail-explicit "$port"
  [ "$status" -eq 0 ]
  [ "$output" = "status:22" ]
  wait "$server_pid" 2>/dev/null || true
}

@test "curl timeout: -m caps transfer duration and exits 28 (CURLE_OPERATION_TIMEDOUT)" {
  port_file="$BATS_TEST_TMPDIR/port_hang.txt"
  "$SERVER_BIN" hang "$port_file" 1 >/dev/null 2>&1 &
  server_pid=$!
  lab_poll 5 test -s "$port_file"
  port=$(cat "$port_file")

  run_lab "$PROBE" timeout-max "$port"
  [ "$status" -eq 0 ]
  [ "$output" = "status:28" ]
  wait "$server_pid" 2>/dev/null || true
}

@test "curl retry: stdout/pipe leaks partial data whereas -o truncates before retry" {
  port_file="$BATS_TEST_TMPDIR/port_pipe.txt"
  "$SERVER_BIN" partial_pipe "$port_file" 4 >/dev/null 2>&1 &
  server_pid=$!
  lab_poll 5 test -s "$port_file"
  port=$(cat "$port_file")

  pipe_out="$BATS_TEST_TMPDIR/pipe_corrupt.txt"
  opt_out="$BATS_TEST_TMPDIR/opt_clean.txt"

  run_lab "$PROBE" pipe-corruption "$port" "$pipe_out" "$opt_out"
  [ "$status" -eq 0 ]
  [ "$output" = "pipe:PARTIAL_HEADER_LEAK_FINAL_VALID opt:FINAL_VALID" ]
  wait "$server_pid" 2>/dev/null || true
}

@test "curl safe download: atomic rename protects destination from partial writes" {
  port_file="$BATS_TEST_TMPDIR/port_safe.txt"
  "$SERVER_BIN" 503_then_200 "$port_file" 3 >/dev/null 2>&1 &
  server_pid=$!
  lab_poll 5 test -s "$port_file"
  port=$(cat "$port_file")

  dest="$BATS_TEST_TMPDIR/final_artifact.txt"
  run_lab "$PROBE" safe-download "http://127.0.0.1:$port" "$dest"
  [ "$status" -eq 0 ]
  [ "$output" = "download:success bytes:10" ]
  [ -f "$dest" ]
  body=$(cat "$dest")
  [ "$body" = "200 OK RES" ]
  wait "$server_pid" 2>/dev/null || true
}

@test "shell matrix: exit status capture across shell families" {
  # shellcheck disable=SC2016 # expansions run under the shell under test
  run_lab_c '
    (exit 22)
    printf "status:%d\n" "$?"
  '
  [ "$status" -eq 0 ]
  family=$(lab_shell_family)
  case "$family" in
    bash | zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      [ "$output" = "status:22" ]
      ;;
    *)
      false
      ;;
  esac
}
