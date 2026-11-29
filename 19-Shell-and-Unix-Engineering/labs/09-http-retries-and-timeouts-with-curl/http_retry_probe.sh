#!/bin/sh
# Probes curl retry and timeout mechanics: connection timeouts, ECONNREFUSED,
# transient HTTP status codes, silent failures without -f, pipe truncation hazards,
# and atomic safe download wrappers.

set -eu

# %{num_retries} (curl 8.9.0+) reports how many retries curl actually made,
# so the connection refused and HTTP 500 probes prove retry behavior, not just
# the final exit status.
probe_connrefused_default() {
  port=$1
  set +e
  retries=$(curl -s -S --retry 2 -o /dev/null -w '%{num_retries}' "http://127.0.0.1:$port" 2>/dev/null)
  status=$?
  set -e
  printf 'status:%d retries:%s\n' "$status" "$retries"
}

probe_connrefused_retry() {
  port=$1
  set +e
  retries=$(curl -s -S --retry 2 --retry-connrefused --retry-delay 0 -o /dev/null -w '%{num_retries}' "http://127.0.0.1:$port" 2>/dev/null)
  status=$?
  set -e
  printf 'status:%d retries:%s\n' "$status" "$retries"
}

probe_transient_503() {
  port=$1
  tmp=$(mktemp)
  set +e
  curl -s -S --retry 3 --retry-delay 0 "http://127.0.0.1:$port" -o "$tmp"
  status=$?
  set -e
  out=$(cat "$tmp")
  rm -f "$tmp"
  printf 'status:%d body:%s\n' "$status" "$out"
}

probe_fail_silent() {
  port=$1
  set +e
  retries=$(curl -s --retry 1 --retry-delay 0 -o /dev/null -w '%{num_retries}' "http://127.0.0.1:$port" 2>/dev/null)
  status=$?
  set -e
  printf 'status:%d retries:%s\n' "$status" "$retries"
}

probe_fail_explicit() {
  port=$1
  set +e
  curl -s -f --retry 1 --retry-delay 0 "http://127.0.0.1:$port" >/dev/null 2>&1
  status=$?
  set -e
  printf 'status:%d\n' "$status"
}

probe_timeout_max() {
  port=$1
  set +e
  curl -s -S -m 1 "http://127.0.0.1:$port" >/dev/null 2>&1
  status=$?
  set -e
  printf 'status:%d\n' "$status"
}

probe_pipe_corruption() {
  port=$1
  pipe_file=$2
  opt_file=$3
  curl -s --retry 1 --retry-delay 0 "http://127.0.0.1:$port" >"$pipe_file"
  curl -s --retry 1 --retry-delay 0 "http://127.0.0.1:$port" -o "$opt_file"
  pipe_body=$(cat "$pipe_file")
  opt_body=$(cat "$opt_file")
  printf 'pipe:%s opt:%s\n' "$pipe_body" "$opt_body"
}

probe_safe_download() {
  url=$1
  dest=$2
  dest_dir=$(dirname "$dest")
  dest_base=$(basename "$dest")
  tmp="$dest_dir/.tmp.$$.$dest_base"

  fail_flag="-f"
  if curl --help 2>&1 | grep -q -- '--fail-with-body'; then
    fail_flag="--fail-with-body"
  fi

  set +e
  # shellcheck disable=SC2086 # fail_flag intentionally unquoted for option expansion
  curl -s -S \
    $fail_flag \
    --connect-timeout 2 \
    --max-time 10 \
    --retry 3 \
    --retry-connrefused \
    --retry-delay 0 \
    -o "$tmp" \
    "$url" >/dev/null 2>&1
  curl_status=$?
  set -e

  if [ "$curl_status" -eq 0 ] && [ -s "$tmp" ]; then
    mv "$tmp" "$dest"
    bytes=$(wc -c <"$dest" | tr -d ' ')
    printf 'download:success bytes:%s\n' "$bytes"
    return 0
  fi

  rm -f "$tmp"
  printf 'download:failed status:%d\n' "$curl_status"
  return 1
}

subcmd=${1:-}
shift || true

case "$subcmd" in
  connrefused-default)
    probe_connrefused_default "$@"
    ;;
  connrefused-retry)
    probe_connrefused_retry "$@"
    ;;
  transient-503)
    probe_transient_503 "$@"
    ;;
  fail-silent)
    probe_fail_silent "$@"
    ;;
  fail-explicit)
    probe_fail_explicit "$@"
    ;;
  timeout-max)
    probe_timeout_max "$@"
    ;;
  pipe-corruption)
    probe_pipe_corruption "$@"
    ;;
  safe-download)
    probe_safe_download "$@"
    ;;
  *)
    printf 'Unknown subcommand: %s\n' "$subcmd" >&2
    exit 1
    ;;
esac
