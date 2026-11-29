#!/bin/sh
# sshwire: decode the wire format of OpenSSH key files with nothing but awk, so the bytes are visible.
# Usage: sshwire.sh pub  KEYFILE.pub   one line "TYPE BASE64 [COMMENT]": print each SSH string field and the fingerprint
#        sshwire.sh priv KEYFILE       an "openssh-key-v1" private key: print the header and the sizes
# Encodings are RFC 4251 section 5: uint32 big-endian, string = uint32 length then bytes, mpint = string in two's complement.
# The private-key layout is PROTOCOL.key in the OpenSSH source tree.
# External helpers: base64 and sha256sum (or shasum) for the fingerprint only.
set -eu

# AWK may be a command plus one argument (for example "busybox awk"); split it by hand so that native zsh,
# which does not field split an unquoted expansion, behaves like the other shells.
run_awk() {
  case ${AWK:-awk} in
    *" "*) "${AWK%% *}" "${AWK#* }" "$@" ;;
    *) "${AWK:-awk}" "$@" ;;
  esac
}

if [ "$#" -ne 2 ]; then
  echo "usage: sshwire.sh pub|priv KEYFILE" >&2
  exit 2
fi
mode=$1
file=$2

case $mode in
  pub)
    b64=$(run_awk '$1 !~ /^#/ && NF >= 2 { print $2; exit }' "$file")
    ;;
  priv)
    b64=$(run_awk '/^-----BEGIN /{ f = 1; next } /^-----END /{ f = 0 } f' "$file" | tr -d '\n')
    ;;
  *)
    echo "sshwire: mode must be pub or priv" >&2
    exit 2
    ;;
esac
if [ -z "$b64" ]; then
  echo "sshwire: no key found in $file" >&2
  exit 1
fi

printf '%s\n' "$b64" | run_awk -v mode="$mode" '
  BEGIN {
    B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    HEX = "0123456789abcdef"
  }
  function hex2(v) { return substr(HEX, int(v / 16) + 1, 1) substr(HEX, v % 16 + 1, 1) }
  function u32(o) { return ((b[o] * 256 + b[o + 1]) * 256 + b[o + 2]) * 256 + b[o + 3] }
  function text(o, len,    i, s, v) {
    s = ""
    for (i = 0; i < len; i++) {
      v = b[o + i]
      if (v < 32 || v > 126) return ""
      s = s sprintf("%c", v)
    }
    return s
  }
  # Bit length of the bytes at o..o+len-1 read as an unsigned integer.
  function bitlen(o, len,    s, t, bits) {
    s = 0
    while (s < len && b[o + s] == 0) s++
    if (s == len) return 0
    t = b[o + s]
    bits = 0
    while (t > 0) { bits++; t = int(t / 2) }
    return bits + 8 * (len - s - 1)
  }
  # Print the string field at offset off (a uint32 length then bytes) under a label; return the offset after it.
  function field(label, off,    len) {
    len = u32(off)
    if (off + 4 + len > n) { printf "%s: truncated (len=%d)\n", label, len; exit 1 }
    if (len > 0 && text(off + 4, len) != "")
      printf "%s: len=%d str=%s\n", label, len, text(off + 4, len)
    else
      printf "%s: len=%d first=%s bits=%d\n", label, len, (len > 0 ? hex2(b[off + 4]) : "-"), bitlen(off + 4, len)
    return off + 4 + len
  }
  {
    # Base64 decode: 6 bits per character, a byte whenever 8 bits are available; "=" ends the data.
    n = 0; acc = 0; nbits = 0
    for (i = 1; i <= length($0); i++) {
      c = substr($0, i, 1)
      if (c == "=") break
      acc = acc * 64 + index(B64, c) - 1
      nbits += 6
      if (nbits >= 8) {
        nbits -= 8
        p = 1
        for (j = 0; j < nbits; j++) p *= 2
        b[n++] = int(acc / p)
        acc = acc % p
      }
    }
    printf "blob_bytes=%d\n", n
    off = 0
    if (mode == "pub") {
      k = 0
      while (off + 4 <= n) {
        k++
        if (k == 1) printf "type=%s\n", text(off + 4, u32(off))
        off = field("field " k, off)
      }
      if (off != n) { printf "trailing_bytes=%d\n", n - off; exit 1 }
    } else {
      # AUTH_MAGIC is "openssh-key-v1" followed by one NUL byte (15 bytes in all).
      printf "magic=%s nul=%d\n", text(0, 14), (b[14] == 0 ? 1 : 0)
      off = 15
      cipher = text(off + 4, u32(off))
      off = field("ciphername", off)
      off = field("kdfname", off)
      # kdfoptions is itself a string whose content is: string salt, uint32 rounds (bcrypt), or empty (none).
      klen = u32(off)
      printf "kdfoptions: len=%d\n", klen
      if (klen > 0) {
        so = field("kdf_salt", off + 4)
        printf "kdf_rounds=%d\n", u32(so)
      }
      off += 4 + klen
      printf "nkeys=%d\n", u32(off)
      nk = u32(off)
      off += 4
      for (i = 1; i <= nk; i++) off = field("publickey" i, off)
      plen = u32(off)
      printf "private_section_bytes=%d\n", plen
      pstart = off + 4
      if (pstart + plen != n) { printf "trailing_bytes=%d\n", n - pstart - plen; exit 1 }
      if (cipher == "none" && text(pstart + 12, u32(pstart + 8)) == "ssh-ed25519") {
        # Unencrypted ed25519 (public 32 B, secret 64 B = seed + public): checkints, four strings, padding 1, 2, 3, ...
        printf "checkint_equal=%d\n", (u32(pstart) == u32(pstart + 4) ? 1 : 0)
        o = pstart + 8
        o = field("private.keytype", o)
        o = field("private.public", o)
        o = field("private.secret", o)
        o = field("private.comment", o)
        pad = pstart + plen - o
        ok = 1
        for (i = 0; i < pad; i++) if (b[o + i] != i + 1) ok = 0
        printf "padding_bytes=%d sequential=%d\n", pad, ok
      }
    }
  }
'

if [ "$mode" = pub ]; then
  # Fingerprint: SHA-256 of the raw blob, base64 without padding (what ssh-keygen -l prints after SHA256:).
  if command -v sha256sum >/dev/null 2>&1; then
    hex=$(printf '%s' "$b64" | base64 -d | sha256sum | run_awk '{ print $1 }')
  elif command -v shasum >/dev/null 2>&1; then
    hex=$(printf '%s' "$b64" | base64 -d | shasum -a 256 | run_awk '{ print $1 }')
  else
    echo "sshwire: need sha256sum or shasum" >&2
    exit 1
  fi
  printf '%s\n' "$hex" | run_awk '
    BEGIN { B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"; HEX = "0123456789abcdef" }
    {
      n = length($0) / 2
      for (i = 0; i < n; i++) by[i] = (index(HEX, substr($0, 2 * i + 1, 1)) - 1) * 16 + index(HEX, substr($0, 2 * i + 2, 1)) - 1
      out = ""
      for (i = 0; i + 2 < n; i += 3) {
        w = (by[i] * 256 + by[i + 1]) * 256 + by[i + 2]
        out = out substr(B64, int(w / 262144) + 1, 1) substr(B64, int(w / 4096) % 64 + 1, 1)
        out = out substr(B64, int(w / 64) % 64 + 1, 1) substr(B64, w % 64 + 1, 1)
      }
      r = n - i
      if (r == 2) {
        w = (by[i] * 256 + by[i + 1]) * 4
        out = out substr(B64, int(w / 4096) + 1, 1) substr(B64, int(w / 64) % 64 + 1, 1) substr(B64, w % 64 + 1, 1)
      } else if (r == 1) {
        w = by[i] * 16
        out = out substr(B64, int(w / 64) + 1, 1) substr(B64, w % 64 + 1, 1)
      }
      printf "fingerprint=SHA256:%s\n", out
    }
  '
fi
