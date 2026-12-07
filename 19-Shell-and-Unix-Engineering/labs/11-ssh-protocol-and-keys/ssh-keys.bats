#!/usr/bin/env bats
# Key material on disk and on the wire: public-key blobs (RFC 4253 section 6.6, RFC 5656, RFC 8709), the
# openssh-key-v1 private format (PROTOCOL.key), and hashed known_hosts lines, all decoded by sshwire.sh
# under the shell under test and compared with what ssh-keygen itself reports.

setup() {
  load ../lib/lab
  load helpers
  need_openssh ssh ssh-keygen
  SSHWIRE=$BATS_TEST_DIRNAME/sshwire.sh
  cd "$BATS_TEST_TMPDIR" || return 1
}

@test "an ed25519 public blob is two strings: the name (11 bytes) and the raw 32-byte key (RFC 8709 section 4)" {
  ssh-keygen -q -t ed25519 -N '' -C lab -f ed
  run_lab "$SSHWIRE" pub ed.pub
  [ "$status" -eq 0 ]
  kv_num blob_bytes -eq 51
  kv_is type ssh-ed25519
  case $output in
    *"field 1: len=11 str=ssh-ed25519"*"field 2: len=32 "*) ;;
    *) false ;;
  esac
  case $output in
    *"field 3"*) false ;;
    *) ;;
  esac
}

@test "an RSA public blob is name, e, n with n as an mpint: 257 bytes with a leading 00 for a 2048-bit modulus" {
  ssh-keygen -q -t rsa -b 2048 -N '' -C lab -f rsa
  run_lab "$SSHWIRE" pub rsa.pub
  [ "$status" -eq 0 ]
  kv_num blob_bytes -eq 279
  case $output in
    *"field 1: len=7 str=ssh-rsa"*) ;;
    *) false ;;
  esac
  case $output in
    *"field 2: len=3 first=01 bits=17"*) ;; # e = 65537
    *) false ;;
  esac
  case $output in
    *"field 3: len=257 first=00 bits=2048"*) ;; # the 00 keeps the mpint non-negative
    *) false ;;
  esac
}

@test "an ECDSA P-256 public blob carries the curve name and an uncompressed point (65 bytes starting 04)" {
  ssh-keygen -q -t ecdsa -b 256 -N '' -C lab -f ec
  run_lab "$SSHWIRE" pub ec.pub
  [ "$status" -eq 0 ]
  kv_num blob_bytes -eq 104
  case $output in
    *"field 1: len=19 str=ecdsa-sha2-nistp256"*"field 2: len=8 str=nistp256"*"field 3: len=65 first=04 "*) ;;
    *) false ;;
  esac
}

@test "the SHA256 fingerprint computed from the blob equals ssh-keygen -l for every key type" {
  ssh-keygen -q -t ed25519 -N '' -C lab -f ed
  ssh-keygen -q -t rsa -b 2048 -N '' -C lab -f rsa
  ssh-keygen -q -t ecdsa -b 256 -N '' -C lab -f ec
  for k in ed rsa ec; do
    run_lab "$SSHWIRE" pub "$k.pub"
    [ "$status" -eq 0 ]
    mine=$(kv fingerprint)
    theirs=$(ssh-keygen -lf "$k.pub")
    read -r _ theirs_fp _ <<<"$theirs"
    [ "$mine" = "$theirs_fp" ]
  done
}

@test "the fingerprint decoder gives the same answer under every awk installed" {
  ssh-keygen -q -t rsa -b 2048 -N '' -C lab -f rsa
  expected=$(ssh-keygen -lf rsa.pub)
  read -r _ expected _ <<<"$expected"
  awk_list=$(lab_awks)
  count=0
  while IFS= read -r awk_cmd; do
    [ -n "$awk_cmd" ] || continue
    AWK=$awk_cmd run_lab "$SSHWIRE" pub rsa.pub
    [ "$status" -eq 0 ]
    kv_is fingerprint "$expected"
    case $output in
      *"field 3: len=257 first=00 bits=2048"*) ;;
      *) false ;;
    esac
    count=$((count + 1))
  done <<<"$awk_list"
  [ "$count" -ge 1 ]
}

@test "an unencrypted openssh-key-v1 file shows its sections: equal checkints, 64-byte secret, comment, padding 1 2 3" {
  ssh-keygen -q -t ed25519 -N '' -C comment-in-the-clear -f ed
  run_lab "$SSHWIRE" priv ed
  [ "$status" -eq 0 ]
  kv_is magic "openssh-key-v1 nul=1"
  case $output in
    *"ciphername: len=4 str=none"*"kdfname: len=4 str=none"*"kdfoptions: len=0"*) ;;
    *) false ;;
  esac
  kv_num nkeys -eq 1
  kv_is checkint_equal 1
  case $output in
    *"private.secret: len=64 "*"private.comment: len=20 str=comment-in-the-clear"*) ;;
    *) false ;;
  esac
  kv_is padding_bytes "1 sequential=1"
  # PROTOCOL.key section 3: padded to the cipher block size, which is 8 for the "none" cipher.
  size=$(kv private_section_bytes)
  [ $((size % 8)) -eq 0 ]
}

@test "a passphrase file uses aes256-ctr with a bcrypt KDF, a 16-byte salt and the rounds given with -a" {
  ssh-keygen -q -t ed25519 -N 'lab-passphrase' -a 9 -C secret-comment -f edpw
  run_lab "$SSHWIRE" priv edpw
  [ "$status" -eq 0 ]
  case $output in
    *"ciphername: len=10 str=aes256-ctr"*"kdfname: len=6 str=bcrypt"*"kdfoptions: len=24"*"kdf_salt: len=16 "*) ;;
    *) false ;;
  esac
  kv_num kdf_rounds -eq 9
  # The public half stays readable without the passphrase; the private section is opaque and padded to 16.
  case $output in
    *"publickey1: len=51 "*) ;;
    *) false ;;
  esac
  size=$(kv private_section_bytes)
  [ $((size % 16)) -eq 0 ]
  case $output in
    *private.*) false ;;
    *) ;;
  esac
  if grep -q secret-comment edpw; then false; fi
}

@test "the default KDF round count is between 16 and 32 (24 until OpenSSH 10.6, 32 after)" {
  ssh-keygen -q -t ed25519 -N 'lab-passphrase' -C lab -f eddef
  run_lab "$SSHWIRE" priv eddef
  [ "$status" -eq 0 ]
  rounds=$(kv kdf_rounds)
  [ "$rounds" -ge 16 ]
  [ "$rounds" -le 32 ]
}

@test "ssh-keygen defaults to ed25519 from OpenSSH 9.5 and to RSA before" {
  ssh-keygen -q -N '' -C lab -f defkey
  run_lab "$SSHWIRE" pub defkey.pub
  [ "$status" -eq 0 ]
  if ssh_at_least 9 5; then
    kv_is type ssh-ed25519
  else
    kv_is type ssh-rsa
  fi
}

@test "ssh-keygen -H hashes known_hosts names as |1|salt|HMAC-SHA1 (20-byte fields) and -F still finds them" {
  ssh-keygen -q -t ed25519 -N '' -C lab -f hostkey
  key=$(cut -d' ' -f1,2 hostkey.pub)
  printf 'example.org,192.0.2.7 %s\n' "$key" >known_hosts
  ssh-keygen -H -f known_hosts >/dev/null 2>&1
  [ -f known_hosts.old ]
  grep -Eq '^\|1\|[A-Za-z0-9+/]{27}=\|[A-Za-z0-9+/]{27}= ssh-ed25519 ' known_hosts
  if grep -q example.org known_hosts; then false; fi
  run ssh-keygen -F example.org -f known_hosts
  [ "$status" -eq 0 ]
  case $output in
    *"Host example.org found"*) ;;
    *) false ;;
  esac
  run ssh-keygen -F other.example -f known_hosts
  [ "$status" -ne 0 ]
}

@test "ssh -Q key lists ssh-ed25519, and ssh-dss is gone from OpenSSH 10.0 (release notes)" {
  run ssh -Q key
  [ "$status" -eq 0 ]
  case $output in
    *ssh-ed25519*) ;;
    *) false ;;
  esac
  if ssh_at_least 10 0; then
    case $output in
      *ssh-dss*) false ;;
      *) ;;
    esac
  fi
}
