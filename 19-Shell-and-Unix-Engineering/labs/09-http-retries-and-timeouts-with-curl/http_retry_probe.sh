#!/bin/sh
# Probes curl retry and timeout mechanics: connection timeouts, ECONNREFUSED,
# transient HTTP status codes, silent failures without -f, pipe truncation hazards,
# and atomic safe download wrappers.

set -eu

# retried CURL-ARG...: run curl with the arguments, the body going to a scratch regular file; set rc
# to its exit status and retries to the number of retries it actually made, so the connection refused
# and HTTP 500 probes prove retry behavior, not just the final exit status. The file is regular because
# before 8.14.0 a retry truncates the output with ftruncate(2), which fails on /dev/null (see devnull).
# %{num_retries} (curl 8.9.0+) reports the count; an older curl rejects the variable ("unknown
# --write-out variable") and prints nothing, so there the count is the number of "Warning: Problem"
# lines, one per retry, which curl prints unless -s silences it.
# The exit status goes in rc, never status: status is a read-only special parameter in native zsh.
retried() {
  body=$(mktemp)
  set +e
  probe=$(curl -s -o /dev/null -w '%{num_retries}' file:///dev/null 2>/dev/null)
  if [ "$probe" = 0 ]; then
    retries=$(curl -s -S -o "$body" -w '%{num_retries}' "$@" 2>/dev/null)
    rc=$?
  else
    log=$(curl --no-progress-meter -o "$body" "$@" 2>&1)
    rc=$?
    retries=$(printf '%s\n' "$log" | grep -c '^Warning: Problem')
  fi
  set -e
  rm -f "$body"
}

probe_connrefused_default() {
  port=$1
  retried --retry 2 "http://127.0.0.1:$port"
  printf 'status:%d retries:%s\n' "$rc" "$retries"
}

probe_connrefused_retry() {
  port=$1
  retried --retry 2 --retry-connrefused --retry-delay 0 "http://127.0.0.1:$port"
  printf 'status:%d retries:%s\n' "$rc" "$retries"
}

probe_transient_503() {
  port=$1
  tmp=$(mktemp)
  set +e
  curl -s -S --retry 3 --retry-delay 0 "http://127.0.0.1:$port" -o "$tmp"
  rc=$?
  set -e
  out=$(cat "$tmp")
  rm -f "$tmp"
  printf 'status:%d body:%s\n' "$rc" "$out"
}

probe_fail_silent() {
  port=$1
  retried --retry 1 --retry-delay 0 "http://127.0.0.1:$port"
  printf 'status:%d retries:%s\n' "$rc" "$retries"
}

# The same retried 500 with the body sent to /dev/null: before curl 8.14.0 the retry has to throw
# the first body away with ftruncate(2), which a character device refuses, so curl stops with 23
# (CURLE_WRITE_ERROR, "Failed to truncate file"); 8.14.0 truncates only regular files.
probe_fail_devnull() {
  port=$1
  set +e
  curl -s --retry 1 --retry-delay 0 -o /dev/null "http://127.0.0.1:$port"
  rc=$?
  set -e
  printf 'status:%d\n' "$rc"
}

probe_fail_explicit() {
  port=$1
  set +e
  curl -s -f --retry 1 --retry-delay 0 "http://127.0.0.1:$port" >/dev/null 2>&1
  rc=$?
  set -e
  printf 'status:%d\n' "$rc"
}

probe_timeout_max() {
  port=$1
  set +e
  curl -s -S -m 1 "http://127.0.0.1:$port" >/dev/null 2>&1
  rc=$?
  set -e
  printf 'status:%d\n' "$rc"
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

  # Plain --help lists only a few options since curl 7.73.0; --help all lists every one.
  fail_flag="-f"
  help=$(curl --help all 2>&1) || help=
  case $help in
    *--fail-with-body*) fail_flag="--fail-with-body" ;;
    *) ;;
  esac

  set +e
  curl -s -S \
    "$fail_flag" \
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
    bytes=$(wc -c <"$dest")
    bytes=$((bytes)) # BSD wc pads the count with spaces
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
  fail-devnull)
    probe_fail_devnull "$@"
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
