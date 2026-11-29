# cert-decode.awk - decode an OpenSSH ssh-ed25519 certificate public key line; run by cert-decode.sh.
function fail(msg, code) {
  print "cert-decode: " msg > "/dev/stderr"
  exit_code = code
  exit code
}
function need(off, k) {
  if (off + k > n) {
    print "cert-decode: truncated at offset " off > "/dev/stderr"
    exit_code = 1
    exit 1
  }
}
function u32(off) {
  need(off, 4)
  return B[off] * 16777216 + B[off + 1] * 65536 + B[off + 2] * 256 + B[off + 3]
}
function hex2(v) {
  return sprintf("%02x", v)
}
function u64(off,   hi, lo, i, s, allff) {
  need(off, 8)
  hi = u32(off)
  lo = u32(off + 4)
  if (hi == 0)
    return sprintf("%.0f", lo)
  allff = 1
  for (i = 0; i < 8; i++)
    if (B[off + i] != 255)
      allff = 0
  if (allff)
    return "forever"
  s = "0x"
  for (i = 0; i < 8; i++)
    s = s hex2(B[off + i])
  return s
}
function text(off, len,   i, s, c) {
  need(off, len)
  s = ""
  for (i = 0; i < len; i++) {
    c = B[off + i]
    if (c >= 32 && c < 127)
      s = s sprintf("%c", c)
    else
      s = s "\\x" hex2(c)
  }
  return s
}
# Walk the options section: name, then a string whose body is empty or one nested string.
function options(label, start, len,   p, end, nl, name, vl, vs, il) {
  p = start
  end = start + len
  names = ""
  while (p < end) {
    nl = u32(p); p += 4
    name = text(p, nl); p += nl
    vl = u32(p); p += 4
    vs = p
    if (vl == 0) {
      print label "." name "="
    } else {
      il = u32(vs)
      if (vl == 4 + il)
        print label "." name "=" text(vs + 4, il)
      else
        print label "." name "=(raw " vl " bytes)"
    }
    p += vl
    names = names (names == "" ? "" : ",") name
  }
  if (p != end) {
    print "cert-decode: option section overruns its length" > "/dev/stderr"
    exit_code = 1
    exit 1
  }
  print label "_names=" names
}
BEGIN {
  b64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
}
NR == 1 {
  nf = split($0, f, " ")
  if (nf < 2)
    fail("not a public key line", 2)
  t = f[2]
  n = 0
  acc = 0
  bits = 0
  for (i = 1; i <= length(t); i++) {
    c = substr(t, i, 1)
    if (c == "=")
      break
    v = index(b64, c) - 1
    if (v < 0)
      fail("bad base64 character", 1)
    acc = acc * 64 + v
    bits += 6
    if (bits >= 8) {
      bits -= 8
      p2 = 1
      for (k = 0; k < bits; k++)
        p2 *= 2
      B[n++] = int(acc / p2) % 256
      acc = acc % p2
    }
  }
}
END {
  if (exit_code != "")
    exit exit_code
  if (n == 0)
    fail("empty input", 2)
  p = 0
  l = u32(p); p += 4
  kt = text(p, l); p += l
  if (kt != "ssh-ed25519-cert-v01@openssh.com")
    fail("not an ssh-ed25519 certificate: " kt, 2)
  print "total_bytes=" n
  print "key_type=" kt
  l = u32(p); p += 4
  print "nonce_len=" l
  p += l
  l = u32(p); p += 4
  print "pubkey_len=" l
  p += l
  print "serial_offset=" p
  print "serial=" u64(p); p += 8
  ct = u32(p); p += 4
  print "cert_type=" ct " (" (ct == 1 ? "user" : (ct == 2 ? "host" : "unknown")) ")"
  l = u32(p); p += 4
  print "key_id=" text(p, l); p += l
  l = u32(p); p += 4
  print "principals_offset=" p
  pend = p + l
  need(p, l)
  list = ""
  cnt = 0
  while (p < pend) {
    pl = u32(p); p += 4
    list = list (cnt ? "," : "") text(p, pl)
    p += pl
    cnt++
  }
  if (p != pend)
    fail("principal list overruns its length", 1)
  print "principals_count=" cnt
  print "principals=" list
  print "valid_after=" u64(p); p += 8
  print "valid_before=" u64(p); p += 8
  l = u32(p); p += 4
  print "critical_len=" l
  options("critical", p, l); p += l
  l = u32(p); p += 4
  print "extensions_len=" l
  options("extension", p, l); p += l
  l = u32(p); p += 4
  print "reserved_len=" l
  p += l
  l = u32(p); p += 4
  print "ca_key_len=" l
  cal = u32(p)
  print "ca_key_type=" text(p + 4, cal)
  p += l
  l = u32(p); p += 4
  print "signature_len=" l
  sl = u32(p)
  print "signature_type=" text(p + 4, sl)
  p += l
  print "trailing_bytes=" (n - p)
}
