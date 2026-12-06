#!/usr/bin/env bats
# Lab for the SSH-Certificates note: sign real certificates with ssh-keygen, decode the wire format
# by hand, and let a real ssh client and a real sshd (inetd mode, no port, no root) accept or refuse them.

setup() {
  load ../lib/lab
  LAB=$BATS_TEST_DIRNAME
  DIR=$BATS_TEST_TMPDIR/w
  ME=$(id -un)
  HOST=lab-host.example
}

# keys: create CA, host CA, user, and host key pairs in DIR.
keys() {
  run_lab "$LAB/init-keys.sh" "$DIR" ca hostca user host
  [ "$status" -eq 0 ]
}

# sign ARGS...: run ssh-keygen -q ARGS under the shell under test; the certificate lands next to the key it signs.
sign() {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'ssh-keygen -q "$@"' sh "$@"
  [ "$status" -eq 0 ]
}

# login CMD...: ssh to HOST through sshd -i with DIR's keys.
login() {
  run_lab "$LAB/sshd-login.sh" "$DIR" "$HOST" "$@"
}

# version_at_least VERSION MAJOR MINOR: VERSION (MAJOR.MINOR or OpenSSH_MAJOR.MINORpN...) is MAJOR.MINOR or later.
version_at_least() {
  local v=${1#OpenSSH_} major minor
  major=${v%%.*}
  minor=${v#*.}
  minor=${minor%%[!0-9]*}
  [ "$major" -gt "$2" ] || { [ "$major" -eq "$2" ] && [ "$minor" -ge "$3" ]; }
}

# sshd_at_least MAJOR MINOR: the sshd that sshd-login.sh runs is OpenSSH MAJOR.MINOR or later.
sshd_at_least() {
  local v
  v=$("$LAB/sshd-login.sh" --version)
  [ -n "$v" ] || {
    echo "cannot read the sshd version" >&2
    return 2
  }
  version_at_least "$v" "$1" "$2"
}

# ssh_at_least MAJOR MINOR: the ssh client on PATH is OpenSSH MAJOR.MINOR or later.
ssh_at_least() {
  local v
  v=$(ssh -V 2>&1)
  version_at_least "$v" "$1" "$2"
}

# log_has TEXT: DIR/sshd.log contains TEXT (fixed string).
log_has() {
  grep -F -- "$1" "$DIR/sshd.log" >/dev/null || {
    echo "missing in sshd.log: $1" >&2
    cat "$DIR/sshd.log" >&2
    return 1
  }
}

# has_line LINE: the last run's output contains LINE as a whole line.
has_line() {
  printf '%s\n' "$output" | grep -Fx -- "$1" >/dev/null || {
    echo "missing line: $1" >&2
    printf '%s\n' "$output" >&2
    return 1
  }
}

# lacks_line LINE: the last run's output does not contain LINE as a whole line.
lacks_line() {
  if printf '%s\n' "$output" | grep -Fx -- "$1" >/dev/null; then
    echo "unexpected line: $1" >&2
    return 1
  fi
}

# file_lacks FILE TEXT: FILE does not contain TEXT (fixed string).
file_lacks() {
  if grep -F -- "$2" "$1" >/dev/null; then
    echo "unexpected in $1: $2" >&2
    return 1
  fi
}

# ca_known_hosts PATTERN: known_hosts trusts the host CA for hosts matching PATTERN.
ca_known_hosts() {
  local fields
  fields=$(cut -d" " -f1,2 "$DIR/hostca.pub")
  printf "%s %s %s\n" "@cert-authority" "$1" "$fields" >"$DIR/known_hosts"
}

# refuse WANT SIGN_ARGS...: sign a user certificate with SIGN_ARGS, log in, and expect refusal with reason WANT.
refuse() {
  local want=$1
  shift
  rm -f "$DIR/user-cert.pub"
  sign -s "$DIR/ca" -I lab-id "$@" "$DIR/user.pub"
  login echo reached
  [ "$status" -eq 255 ] || {
    echo "case '$want': status $status: $output" >&2
    return 1
  }
  [ "$output" != reached ]
  # sshd 10.1 added a line naming the refused certificate; before it only the failure line identifies it
  if sshd_at_least 10 1; then
    log_has 'Refusing certificate ID "lab-id" serial=0'
  else
    log_has "Failed publickey for $ME from"
    log_has 'ID lab-id (serial 0) CA ED25519'
  fi
  log_has "$want"
}

@test "the shell family under test is one this lab knows" {
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) true ;;
    *) false ;;
  esac
}

@test "decoder: every wire field equals what ssh-keygen was told to sign, under every awk" {
  keys
  sign -s "$DIR/ca" -I lab-id -n alice,bob -z 42 -V 20300101Z:20310101Z \
    -O force-command=/bin/true -O source-address=192.0.2.0/24 "$DIR/user.pub"
  local awks=0 a awk_list
  awk_list=$(lab_awks)
  while IFS= read -r a; do
    awks=$((awks + 1))
    AWK=$a run_lab "$LAB/cert-decode.sh" "$DIR/user-cert.pub"
    [ "$status" -eq 0 ] || {
      echo "awk '$a': $output" >&2
      return 1
    }
    has_line 'key_type=ssh-ed25519-cert-v01@openssh.com'
    has_line 'nonce_len=32'
    has_line 'pubkey_len=32'
    has_line 'serial=42'
    has_line 'cert_type=1 (user)'
    has_line 'key_id=lab-id'
    has_line 'principals_count=2'
    has_line 'principals=alice,bob'
    has_line 'valid_after=1893456000'
    has_line 'valid_before=1924992000'
    has_line 'critical.force-command=/bin/true'
    has_line 'critical.source-address=192.0.2.0/24'
    has_line 'critical_names=force-command,source-address'
    has_line 'extension_names=permit-X11-forwarding,permit-agent-forwarding,permit-port-forwarding,permit-pty,permit-user-rc'
    has_line 'reserved_len=0'
    has_line 'ca_key_len=51'
    has_line 'ca_key_type=ssh-ed25519'
    has_line 'signature_len=83'
    has_line 'signature_type=ssh-ed25519'
    has_line 'trailing_bytes=0'
  done <<<"$awk_list"
  [ "$awks" -ge 1 ]
}

@test "decoder agrees with ssh-keygen -L on the same certificate" {
  keys
  sign -s "$DIR/ca" -I lab-id -n alice,bob -z 42 -V 20300101Z:20310101Z -O force-command=/bin/true "$DIR/user.pub"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'TZ=UTC ssh-keygen -L -f "$1"' sh "$DIR/user-cert.pub"
  [ "$status" -eq 0 ]
  [[ $output == *'Type: ssh-ed25519-cert-v01@openssh.com user certificate'* ]]
  [[ $output == *'Key ID: "lab-id"'* ]]
  [[ $output == *'Serial: 42'* ]]
  [[ $output == *'Valid: from 2030-01-01T00:00:00 to 2031-01-01T00:00:00'* ]]
  [[ $output == *'force-command /bin/true'* ]]
  [[ $output == *'Signing CA: ED25519 SHA256:'*'(using ssh-ed25519)'* ]]
}

@test "extensions are sorted by name on the wire and -O clear removes the defaults" {
  keys
  sign -s "$DIR/ca" -I lab-id -n "$ME" -O clear -O permit-pty -O permit-X11-forwarding "$DIR/user.pub"
  run_lab "$LAB/cert-decode.sh" "$DIR/user-cert.pub"
  [ "$status" -eq 0 ]
  has_line 'critical_len=0'
  has_line 'extension_names=permit-X11-forwarding,permit-pty'
}

@test "an RSA CA signs with rsa-sha2-512 while the CA key blob still says ssh-rsa" {
  keys
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'ssh-keygen -q -t rsa -b 2048 -N "" -f "$1"' sh "$DIR/rsaca"
  [ "$status" -eq 0 ]
  sign -s "$DIR/rsaca" -I lab-id -n "$ME" "$DIR/user.pub"
  run_lab "$LAB/cert-decode.sh" "$DIR/user-cert.pub"
  [ "$status" -eq 0 ]
  has_line 'key_type=ssh-ed25519-cert-v01@openssh.com'
  has_line 'ca_key_type=ssh-rsa'
  has_line 'signature_type=rsa-sha2-512'
}

@test "-V +1h backdates the start by at least 59 and under 119 seconds and ends one hour out" {
  keys
  local before after va vb
  before=$(date +%s)
  sign -s "$DIR/ca" -I lab-id -n "$ME" -V +1h "$DIR/user.pub"
  after=$(date +%s)
  run_lab "$LAB/cert-decode.sh" "$DIR/user-cert.pub"
  [ "$status" -eq 0 ]
  va=$(printf '%s\n' "$output" | sed -n 's/^valid_after=//p')
  vb=$(printf '%s\n' "$output" | sed -n 's/^valid_before=//p')
  [ "$va" -le $((after - 59)) ]
  [ "$va" -gt $((before - 119)) ]
  [ "$vb" -ge $((before + 3600)) ]
  [ "$vb" -le $((after + 3600)) ]
}

@test "decoder: a plain public key and a truncated certificate are rejected with distinct statuses" {
  keys
  run_lab "$LAB/cert-decode.sh" "$DIR/user.pub"
  [ "$status" -eq 2 ]
  [[ $output == *'not an ssh-ed25519 certificate'* ]]
  sign -s "$DIR/ca" -I lab-id -n "$ME" "$DIR/user.pub"
  awk '{ print $1, substr($2, 1, 80) }' "$DIR/user-cert.pub" >"$DIR/cut-cert.pub"
  run_lab "$LAB/cert-decode.sh" "$DIR/cut-cert.pub"
  [ "$status" -eq 1 ]
  [[ $output == *'truncated at offset'* ]]
}

@test "flipping one bit-group inside the serial keeps the structure valid but breaks the CA signature" {
  keys
  sign -s "$DIR/ca" -I lab-id -n "$ME" -z 42 "$DIR/user.pub"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'ssh-keygen -L -f "$1"' sh "$DIR/user-cert.pub"
  [ "$status" -eq 0 ]
  run_lab "$LAB/cert-decode.sh" "$DIR/user-cert.pub"
  local off g
  off=$(printf '%s\n' "$output" | sed -n 's/^serial_offset=//p')
  g=$(((off + 2) / 3))
  awk -v g="$g" '{ i = 4 * g + 1; c = substr($2, i, 1); r = (c == "A") ? "B" : "A"; print $1, substr($2, 1, i - 1) r substr($2, i + 1), $3 }' \
    "$DIR/user-cert.pub" >"$DIR/tampered-cert.pub"
  run_lab "$LAB/cert-decode.sh" "$DIR/tampered-cert.pub"
  [ "$status" -eq 0 ]
  lacks_line 'serial=42'
  has_line "principals=$ME"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'ssh-keygen -L -f "$1"' sh "$DIR/tampered-cert.pub"
  [ "$status" -ne 0 ]
  [[ $output == *'incorrect signature'* ]]
}

@test "sshd accepts a certificate signed by TrustedUserCAKeys and logs the key id, serial, and CA" {
  keys
  sign -s "$DIR/ca" -I lab-id -n "$ME" -z 42 "$DIR/user.pub"
  login echo hello
  [ "$status" -eq 0 ]
  [ "$output" = hello ]
  log_has 'Accepted certificate ID "lab-id" (serial 42) signed by ED25519 CA SHA256:'
  log_has "via $DIR/ca.pub"
  log_has "Accepted publickey for $ME"
  log_has 'ED25519-CERT SHA256:'
}

@test "the same key without its certificate is refused" {
  keys
  sign -s "$DIR/ca" -I lab-id -n "$ME" "$DIR/user.pub"
  rm "$DIR/user-cert.pub"
  login echo reached
  [ "$status" -eq 255 ]
  [ "$output" != reached ]
  file_lacks "$DIR/sshd.log" 'Accepted certificate'
}

@test "sshd refuses the wrong principal, an expired or future validity, no principals, and a wildcard user principal" {
  keys
  refuse 'Certificate invalid: name is not a listed principal' -n mallory
  refuse 'Certificate invalid: expired' -n "$ME" -V -2h:-1h
  refuse 'Certificate invalid: not yet valid' -n "$ME" -V +1h:+2h
  refuse 'Certificate lacks principal list'
  refuse 'Certificate invalid: name is not a listed principal' -n '*'
}

@test "an unknown critical option refuses the certificate and an unknown extension is ignored" {
  keys
  refuse 'Invalid certificate options' -n "$ME" -O critical:bogus@example.com
  log_has 'Certificate critical option "bogus@example.com" is not supported'
  rm "$DIR/user-cert.pub"
  sign -s "$DIR/ca" -I lab-id -n "$ME" -O extension:bogus@example.com "$DIR/user.pub"
  login echo ok
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
  log_has 'Certificate extension "bogus@example.com" is not supported'
}

@test "force-command replaces the command the client asked for" {
  keys
  sign -s "$DIR/ca" -I lab-id -n "$ME" -O 'force-command=printf %s FORCED' "$DIR/user.pub"
  login echo requested
  [ "$status" -eq 0 ]
  [ "$output" = FORCED ]
}

@test "source-address refuses a login from outside the listed network" {
  keys
  refuse 'Refused by certificate options' -n "$ME" -O source-address=192.0.2.0/24
}

@test "AuthorizedPrincipalsFile maps a role principal to the account and makes the username principal insufficient" {
  keys
  printf '%s\n' role-admin >"$DIR/principals"
  sign -s "$DIR/ca" -I lab-id -n role-admin "$DIR/user.pub"
  LAB_SSHD_EXTRA="AuthorizedPrincipalsFile $DIR/principals" login echo ok
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
  sign -s "$DIR/ca" -I lab-id -n "$ME" "$DIR/user.pub"
  LAB_SSHD_EXTRA="AuthorizedPrincipalsFile $DIR/principals" login echo reached
  [ "$status" -eq 255 ]
  log_has 'Certificate does not contain an authorized principal'
}

@test "a cert-authority line in authorized_keys with principals= replaces the username match" {
  keys
  {
    printf 'cert-authority,principals="role-x" '
    cat "$DIR/ca.pub"
  } >"$DIR/ak"
  sign -s "$DIR/ca" -I lab-id -n role-x "$DIR/user.pub"
  LAB_SSHD_EXTRA="TrustedUserCAKeys none
AuthorizedKeysFile $DIR/ak" login echo ok
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
  log_has "found at $DIR/ak:1"
  sign -s "$DIR/ca" -I lab-id -n "$ME" "$DIR/user.pub"
  LAB_SSHD_EXTRA="TrustedUserCAKeys none
AuthorizedKeysFile $DIR/ak" login echo reached
  [ "$status" -eq 255 ]
  log_has 'Certificate does not contain an authorized principal'
}

@test "CASignatureAlgorithms refuses a certificate signed with an algorithm outside the list" {
  keys
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'ssh-keygen -q -t rsa -b 2048 -N "" -f "$1"' sh "$DIR/rsaca"
  [ "$status" -eq 0 ]
  sign -s "$DIR/rsaca" -I lab-id -n "$ME" "$DIR/user.pub"
  LAB_SSHD_EXTRA="TrustedUserCAKeys $DIR/rsaca.pub" login echo ok
  [ "$status" -eq 0 ]
  LAB_SSHD_EXTRA="TrustedUserCAKeys $DIR/rsaca.pub
CASignatureAlgorithms ssh-ed25519" login echo reached
  [ "$status" -eq 255 ]
  [ "$output" != reached ]
  # sshd 10.6 names the option; earlier releases print the algorithm and the generic library error
  if sshd_at_least 10 6; then
    log_has 'certificate signature algorithm not in CASignatureAlgorithm'
  else
    log_has 'certificate signature algorithm rsa-sha2-512: signature algorithm not supported'
  fi
}

@test "a KRL serial range revokes the certificate in ssh-keygen -Q and in sshd, and spares serials outside it" {
  keys
  printf 'serial: 40-50\n' >"$DIR/spec"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'ssh-keygen -q -k -f "$1" -s "$2" "$3"' sh "$DIR/krl" "$DIR/ca.pub" "$DIR/spec"
  [ "$status" -eq 0 ]
  sign -s "$DIR/ca" -I lab-id -n "$ME" -z 42 "$DIR/user.pub"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'ssh-keygen -Q -f "$1" "$2"' sh "$DIR/krl" "$DIR/user-cert.pub"
  [ "$status" -eq 1 ]
  [[ $output == *REVOKED* ]]
  LAB_SSHD_EXTRA="RevokedKeys $DIR/krl" login echo reached
  [ "$status" -eq 255 ]
  [ "$output" != reached ]
  log_has "revoked by file $DIR/krl"
  sign -s "$DIR/ca" -I lab-id -n "$ME" -z 51 "$DIR/user.pub"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'ssh-keygen -Q -f "$1" "$2"' sh "$DIR/krl" "$DIR/user-cert.pub"
  [ "$status" -eq 0 ]
  LAB_SSHD_EXTRA="RevokedKeys $DIR/krl" login echo ok
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
}

@test "serial 0 is never matched by a serial KRL entry, but a key id entry revokes it" {
  keys
  printf 'serial: 1-1000\n' >"$DIR/spec-serial"
  printf 'id: lab-id\n' >"$DIR/spec-id"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'ssh-keygen -q -k -f "$1" -s "$2" "$3" && ssh-keygen -q -k -f "$4" -s "$2" "$5"' sh \
    "$DIR/krl-serial" "$DIR/ca.pub" "$DIR/spec-serial" "$DIR/krl-id" "$DIR/spec-id"
  [ "$status" -eq 0 ]
  sign -s "$DIR/ca" -I lab-id -n "$ME" "$DIR/user.pub"
  run_lab "$LAB/cert-decode.sh" "$DIR/user-cert.pub"
  has_line 'serial=0'
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'ssh-keygen -Q -f "$1" "$2"' sh "$DIR/krl-serial" "$DIR/user-cert.pub"
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'ssh-keygen -Q -f "$1" "$2"' sh "$DIR/krl-id" "$DIR/user-cert.pub"
  [ "$status" -eq 1 ]
}

@test "revoking the CA public key in a KRL revokes every certificate it signed" {
  keys
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'ssh-keygen -q -k -f "$1" "$2"' sh "$DIR/krl-ca" "$DIR/ca.pub"
  [ "$status" -eq 0 ]
  sign -s "$DIR/ca" -I lab-id -n "$ME" -z 9 "$DIR/user.pub"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'ssh-keygen -Q -f "$1" "$2"' sh "$DIR/krl-ca" "$DIR/user-cert.pub"
  [ "$status" -eq 1 ]
  LAB_SSHD_EXTRA="RevokedKeys $DIR/krl-ca" login echo reached
  [ "$status" -eq 255 ]
  [ "$output" != reached ]
  log_has "revoked by file $DIR/krl-ca"
}

@test "an unreadable RevokedKeys file refuses every public key login, valid certificates included" {
  keys
  sign -s "$DIR/ca" -I lab-id -n "$ME" "$DIR/user.pub"
  LAB_SSHD_EXTRA="RevokedKeys $DIR/does-not-exist" login echo reached
  [ "$status" -eq 255 ]
  [ "$output" != reached ]
  log_has "in revoked keys file $DIR/does-not-exist"
}

@test "a host certificate is accepted with no host key line, only the CA line" {
  keys
  sign -s "$DIR/ca" -I user-id -n "$ME" "$DIR/user.pub"
  sign -s "$DIR/hostca" -I host-id -h -n "$HOST" "$DIR/host.pub"
  ca_known_hosts "$HOST"
  LAB_STRICT=yes LAB_SSHD_EXTRA="HostCertificate $DIR/host-cert.pub" login echo ok
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
  kh_lines=$(grep -c "" "$DIR/known_hosts")
  [ "$kh_lines" = 1 ]
  file_lacks "$DIR/ssh.err" 'Permanently added'
}

@test "a host certificate whose principals omit the name used is refused, and a wildcard principal matches" {
  keys
  sign -s "$DIR/ca" -I user-id -n "$ME" "$DIR/user.pub"
  ca_known_hosts "*.example"
  sign -s "$DIR/hostca" -I host-id -h -n other.example "$DIR/host.pub"
  LAB_STRICT=yes LAB_SSHD_EXTRA="HostCertificate $DIR/host-cert.pub" login echo reached
  [ "$status" -eq 255 ]
  [ "$output" != reached ]
  grep -F 'Certificate invalid: name is not a listed principal' "$DIR/ssh.err"
  grep -F 'Host key verification failed.' "$DIR/ssh.err"
  sign -s "$DIR/hostca" -I host-id -h -n '*.example' "$DIR/host.pub"
  LAB_STRICT=yes LAB_SSHD_EXTRA="HostCertificate $DIR/host-cert.pub" login echo ok
  # Before OpenSSH 10.3 the client called match_pattern with the principal as the string and the
  # host name as the pattern, so a wildcard principal never matched; 10.3 swapped them
  if ssh_at_least 10 3; then
    [ "$status" -eq 0 ]
    [ "$output" = ok ]
  else
    [ "$status" -eq 255 ]
    [ "$output" != ok ]
    grep -F 'Certificate invalid: name is not a listed principal' "$DIR/ssh.err"
  fi
}

@test "a host certificate signed by a CA the client does not list is refused under strict checking" {
  keys
  sign -s "$DIR/ca" -I user-id -n "$ME" "$DIR/user.pub"
  sign -s "$DIR/ca" -I host-id -h -n "$HOST" "$DIR/host.pub"
  ca_known_hosts "*.example"
  LAB_STRICT=yes LAB_SSHD_EXTRA="HostCertificate $DIR/host-cert.pub" login echo reached
  [ "$status" -eq 255 ]
  [ "$output" != reached ]
  grep -F 'Host key verification failed.' "$DIR/ssh.err"
}
