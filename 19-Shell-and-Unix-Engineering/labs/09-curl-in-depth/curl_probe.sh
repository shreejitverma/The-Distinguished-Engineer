#!/bin/sh
# curl_probe.sh: probe curl behavior under various option combinations.
# Usage: curl_probe.sh <mode> <port> [args...]

set -eu

mode="${1:-}"
port="${2:-}"
shift 2 2>/dev/null || true

case "$mode" in
  probe_status)
    url_path="${1:-/status/200}"
    flag="${2:-none}"
    body_file="$(mktemp "${TMPDIR:-/tmp}/curl_body.XXXXXX")"

    rc=0
    case "$flag" in
      fail)
        curl -s -f -o "$body_file" "http://127.0.0.1:$port$url_path" >/dev/null 2>&1 || rc=$?
        ;;
      fail_with_body)
        curl -s --fail-with-body -o "$body_file" "http://127.0.0.1:$port$url_path" >/dev/null 2>&1 || rc=$?
        ;;
      none)
        curl -s -o "$body_file" "http://127.0.0.1:$port$url_path" >/dev/null 2>&1 || rc=$?
        ;;
      *)
        rm -f "$body_file"
        echo "unknown flag" >&2
        exit 1
        ;;
    esac

    body="$(cat "$body_file")"
    rm -f "$body_file"
    printf 'exit_code=%d\n' "$rc"
    printf 'body=%s\n' "$body"
    ;;

  probe_writeout)
    out="$(curl -s -o /dev/null -w 'code=%{http_code} size=%{size_download} type=%{content_type}\n' "http://127.0.0.1:$port/status/200")"
    printf '%s\n' "$out"
    ;;

  probe_payload)
    file="$1"
    tmp_d="$(mktemp "${TMPDIR:-/tmp}/curl_d.XXXXXX")"
    tmp_bin="$(mktemp "${TMPDIR:-/tmp}/curl_bin.XXXXXX")"

    # shellcheck disable=SC2086 # intentional curl arguments
    curl -s -d @"$file" -o "$tmp_d" "http://127.0.0.1:$port/echo_body"
    curl -s --data-binary @"$file" -o "$tmp_bin" "http://127.0.0.1:$port/echo_body"

    d_len="$(wc -c <"$tmp_d" | tr -d ' ')"
    bin_len="$(wc -c <"$tmp_bin" | tr -d ' ')"
    rm -f "$tmp_d" "$tmp_bin"

    printf 'd_len=%s\n' "$d_len"
    printf 'bin_len=%s\n' "$bin_len"
    ;;

  probe_globoff)
    # Test curl URL globbing failure on brackets vs --globoff
    rc_no_g=0
    curl -s -o /dev/null "http://127.0.0.1:$port/status/200?filter[id]=1" >/dev/null 2>&1 || rc_no_g=$?

    rc_g=0
    curl -s -g -o /dev/null "http://127.0.0.1:$port/status/200?filter[id]=1" >/dev/null 2>&1 || rc_g=$?

    printf 'no_g_exit=%d\n' "$rc_no_g"
    printf 'with_g_exit=%d\n' "$rc_g"
    ;;

  probe_config)
    token="$1"
    # Pass credentials via config on stdin to avoid ps inspection
    hdr="$(printf 'header = "Authorization: Bearer %s"\n' "$token" | curl -s -K - "http://127.0.0.1:$port/check_headers")"
    case "$hdr" in
      *"Authorization: Bearer $token"*)
        printf 'auth_sent=yes\n'
        ;;
      *)
        printf 'auth_sent=no\n'
        ;;
    esac
    ;;

  probe_headers)
    hdr="$(curl -s -H "Accept:" -H "X-Custom;" "http://127.0.0.1:$port/check_headers")"
    case "$hdr" in
      *"Accept:"*)
        printf 'accept_omitted=no\n'
        ;;
      *)
        printf 'accept_omitted=yes\n'
        ;;
    esac

    case "$hdr" in
      *"X-Custom:"*)
        printf 'custom_sent=yes\n'
        ;;
      *)
        printf 'custom_sent=no\n'
        ;;
    esac
    ;;

  probe_redirect)
    # Test redirect handling with -L
    out="$(curl -s -L "http://127.0.0.1:$port/redirect")"
    printf 'redirect_body=%s\n' "$out"
    ;;

  probe_x_redirect)
    # -X POST -d -L keeps the POST verb after a redirect; plain -d -L switches to GET
    for code in 301 302 303; do
      x="$(curl -s -L -X POST -d x=1 "http://127.0.0.1:$port/redir/$code")"
      d="$(curl -s -L -d x=1 "http://127.0.0.1:$port/redir/$code")"
      printf 'x_%s=%s\n' "$code" "$x"
      printf 'd_%s=%s\n' "$code" "$d"
    done
    ;;

  *)
    echo "Usage: $0 <mode> <port> [args...]" >&2
    exit 1
    ;;
esac
