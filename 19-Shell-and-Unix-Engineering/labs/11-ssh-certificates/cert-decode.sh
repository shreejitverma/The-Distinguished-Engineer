#!/bin/sh
# cert-decode.sh CERT.pub - print the wire fields of an OpenSSH ssh-ed25519 user or host certificate.
# Pure sh and awk: cert-decode.awk decodes the base64 text by hand, so the field layout is visible
# and no interpreter beyond awk is needed. Set AWK to pick the awk implementation (default: awk;
# "busybox awk" is also accepted).
# Exit status: 0 decoded, 1 malformed or truncated, 2 not an ssh-ed25519 certificate or bad usage.
set -eu

if [ "$#" -ne 1 ]; then
  echo "usage: cert-decode.sh CERT.pub" >&2
  exit 2
fi
case $0 in
  */*) here=${0%/*} ;;
  *) here=. ;;
esac
prog=$here/cert-decode.awk
awk_cmd=${AWK:-awk}
if [ "$awk_cmd" = "busybox awk" ]; then
  busybox awk -f "$prog" "$1"
else
  "$awk_cmd" -f "$prog" "$1"
fi
