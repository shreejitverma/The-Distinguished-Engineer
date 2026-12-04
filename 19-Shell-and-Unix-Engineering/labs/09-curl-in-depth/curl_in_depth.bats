#!/usr/bin/env bats
# Tests for curl in Depth: HTTP status codes vs exit codes, write-out metrics,
# payload newline stripping, URL globbing hazards, and safe credential passing.

setup() {
  load ../lib/lab
  # Every test drives curl: where it is absent (the matrix images do not install it yet) each test
  # is reported as skipped with the reason, never as a pass.
  command -v curl >/dev/null 2>&1 || skip "curl is not installed here"
  LAB="$BATS_TEST_DIRNAME"
  SERVER_BIN="$BATS_TEST_TMPDIR/http_mock"
  PORT_FILE="$BATS_TEST_TMPDIR/port.txt"

  "${CC:-cc}" -Wall -Wextra -Werror -o "$SERVER_BIN" "$LAB/http_mock.c"
  [ -x "$SERVER_BIN" ]

  "$SERVER_BIN" "$PORT_FILE" &
  SERVER_PID=$!

  lab_poll 5 test -s "$PORT_FILE"
  PORT="$(cat "$PORT_FILE")"
  [ -n "$PORT" ]
  [ "$PORT" -gt 0 ]
}

teardown() {
  if [ -n "${SERVER_PID-}" ]; then
    kill "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
  fi
}

assert_value() {
  printf '%s\n' "$output" | grep -Fqx -- "$1=$2"
}

@test "curl exits 0 on HTTP 200 and captures response body" {
  run_lab "$LAB/curl_probe.sh" probe_status "$PORT" /status/200 none
  [ "$status" -eq 0 ]
  assert_value exit_code 0
  assert_value body "OK"
}

@test "curl exits 0 on HTTP 404 by default but exits 22 with -f" {
  # Default behavior: exits 0, outputs 404 body
  run_lab "$LAB/curl_probe.sh" probe_status "$PORT" /status/404 none
  [ "$status" -eq 0 ]
  assert_value exit_code 0
  assert_value body "Not Found"

  # With -f (--fail): exits 22 (CURLE_HTTP_RETURNED_ERROR), discards body
  run_lab "$LAB/curl_probe.sh" probe_status "$PORT" /status/404 fail
  [ "$status" -eq 0 ]
  assert_value exit_code 22
  assert_value body ""
}

@test "curl --fail-with-body exits 22 on HTTP 500 while preserving response body" {
  run_lab "$LAB/curl_probe.sh" probe_status "$PORT" /status/500 fail_with_body
  [ "$status" -eq 0 ]
  assert_value exit_code 22
  assert_value body '{"error":"server_failure"}'
}

@test "curl -w extracts HTTP status code, download size, and content type" {
  run_lab "$LAB/curl_probe.sh" probe_writeout "$PORT"
  [ "$status" -eq 0 ]
  [ "$output" = "code=200 size=2 type=text/plain" ]
}

@test "curl -d strips newlines from payload files while --data-binary preserves them" {
  payload="$BATS_TEST_TMPDIR/multiline.txt"
  printf 'line1\nline2\nline3\n' >"$payload"

  run_lab "$LAB/curl_probe.sh" probe_payload "$PORT" "$payload"
  [ "$status" -eq 0 ]
  # Stripped: 'line1line2line3' (15 bytes); binary: 'line1\nline2\nline3\n' (18 bytes)
  assert_value d_len 15
  assert_value bin_len 18
}

@test "unquoted URL brackets fail with exit 3 unless -g (--globoff) is passed" {
  run_lab "$LAB/curl_probe.sh" probe_globoff "$PORT"
  [ "$status" -eq 0 ]
  assert_value no_g_exit 3
  assert_value with_g_exit 0
}

@test "curl -K - passes bearer token via stdin avoiding process table leakage" {
  token="test-secret-token-xyz123"
  run_lab "$LAB/curl_probe.sh" probe_config "$PORT" "$token"
  [ "$status" -eq 0 ]
  assert_value auth_sent "yes"
}

@test "curl -H empty header removes default while semicolon sends empty value" {
  run_lab "$LAB/curl_probe.sh" probe_headers "$PORT"
  [ "$status" -eq 0 ]
  assert_value accept_omitted "yes"
  assert_value custom_sent "yes"
}

@test "curl -L follows 303 redirect to destination URL" {
  run_lab "$LAB/curl_probe.sh" probe_redirect "$PORT"
  [ "$status" -eq 0 ]
  assert_value redirect_body "OK"
}

@test "curl -X POST -d -L keeps POST without a body after 301, 302, and 303 while -d -L sends GET" {
  run_lab "$LAB/curl_probe.sh" probe_x_redirect "$PORT"
  [ "$status" -eq 0 ]
  for code in 301 302 303; do
    assert_value "x_$code" "method=POST content_length=absent"
    assert_value "d_$code" "method=GET content_length=absent"
  done
}
