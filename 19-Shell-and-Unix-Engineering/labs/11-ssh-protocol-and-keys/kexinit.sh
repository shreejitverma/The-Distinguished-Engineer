#!/bin/sh
# kexinit: decode the first bytes a client sent: the identification line and the unencrypted SSH_MSG_KEXINIT.
# Usage: kexinit.sh CAPTURE
# RFC 4253 section 4.2 (identification string), section 6 (binary packet: no cipher and no MAC yet), section 7.1 (KEXINIT).
# Prints key=value lines; a capture that holds only the identification line prints "packet=none".
set -eu

# AWK may be a command plus one argument (for example "busybox awk"); split it by hand so that native zsh,
# which does not field split an unquoted expansion, behaves like the other shells.
run_awk() {
  case ${AWK:-awk} in
    *" "*) "${AWK%% *}" "${AWK#* }" "$@" ;;
    *) "${AWK:-awk}" "$@" ;;
  esac
}

if [ "$#" -ne 1 ] || [ ! -f "$1" ]; then
  echo "usage: kexinit.sh CAPTURE" >&2
  exit 2
fi

od -An -v -tx1 "$1" | run_awk '
  BEGIN { HEX = "0123456789abcdef"; split("kex_algorithms server_host_key_algorithms encryption_c2s encryption_s2c mac_c2s mac_s2c compression_c2s compression_s2c languages_c2s languages_s2c", NAMES, " ") }
  { for (i = 1; i <= NF; i++) b[n++] = (index(HEX, substr($i, 1, 1)) - 1) * 16 + index(HEX, substr($i, 2, 1)) - 1 }
  function u32(o) { return ((b[o] * 256 + b[o + 1]) * 256 + b[o + 2]) * 256 + b[o + 3] }
  function str(o, len,    i, s) { s = ""; for (i = 0; i < len; i++) s = s sprintf("%c", b[o + i]); return s }
  END {
    # Identification line: up to and including CR LF.
    for (e = 0; e < n && b[e] != 10; e++) { }
    if (e == n) { print "ident=none"; exit 1 }
    printf "ident=%s\n", str(0, (b[e - 1] == 13 ? e - 1 : e))
    printf "ident_ends_crlf=%d\n", (b[e - 1] == 13 ? 1 : 0)
    printf "ident_bytes=%d\n", e + 1
    off = e + 1
    if (off >= n) { print "packet=none"; exit 0 }
    plen = u32(off); pad = b[off + 4]; msg = b[off + 5]
    printf "packet_length=%d\npadding_length=%d\nmsg=%d\n", plen, pad, msg
    printf "bytes_after_ident=%d\n", n - off
    printf "aligned8=%d\n", ((plen + 4) % 8 == 0 ? 1 : 0)
    printf "complete=%d\n", (n - off == plen + 4 ? 1 : 0)
    p = off + 6 + 16
    for (k = 1; k <= 10; k++) {
      len = u32(p); p += 4
      printf "%s=%s\n", NAMES[k], str(p, len)
      p += len
    }
    printf "first_kex_packet_follows=%d\n", b[p]
    printf "reserved=%d\n", u32(p + 1)
    printf "payload_end_matches=%d\n", (p + 5 == off + 4 + plen - pad ? 1 : 0)
  }
'
