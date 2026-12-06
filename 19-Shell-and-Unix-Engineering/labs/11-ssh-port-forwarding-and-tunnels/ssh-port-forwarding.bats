#!/usr/bin/env bats
# Tests for SSH port forwarding, run against a real ssh and a real sshd (sshd -i over ProxyCommand).
# Every scenario is driven by sshlab.sh under the shell under test; fwdprobe is the C probe.

setup_file() {
  export FWDPROBE="$BATS_FILE_TMPDIR/fwdprobe"
  "${CC:-cc}" -Wall -Wextra -Werror -O1 -o "$FWDPROBE" "$BATS_TEST_DIRNAME/fwdprobe.c"
}

setup() {
  load ../lib/lab
  LAB="$BATS_TEST_DIRNAME/sshlab.sh"
}

# new_lab [SSHD_CONFIG_LINE...]: a fresh directory d with keys and an sshd_config.
new_lab() {
  d=$(mktemp -d "$BATS_TEST_TMPDIR/lab.XXXXXX")
  run_lab "$LAB" init "$d" "$@"
  [ "$status" -eq 0 ]
  [ "$output" = "init=ok" ]
}

# run_shown ARG...: run_lab, then print its output, which bats shows only for a failed test, so a
# failed probe of a remote forward reports sshlab's explanation (probe status, stderr, sshd binds).
run_shown() {
  run_lab "$@"
  printf '%s\n' "$output"
}

# ssh_at_least MAJOR MINOR: the ssh client on PATH is OpenSSH MAJOR.MINOR or later (`ssh -V` prints "OpenSSH_10.0p2 ...").
ssh_at_least() {
  local v major minor
  v=$(ssh -V 2>&1)
  v=${v#OpenSSH_}
  major=${v%%.*}
  minor=${v#*.}
  minor=${minor%%[!0-9]*}
  [ "$major" -gt "$1" ] || { [ "$major" -eq "$1" ] && [ "$minor" -ge "$2" ]; }
}

# has_line TEXT: $output has a line equal to TEXT. Returns non-zero (failing the test) if not.
has_line() {
  printf '%s\n' "$output" | grep -Fxq -e "$1"
}

# field NAME: set value to the text after NAME= on the first such line of $output.
field() {
  value=$(sed -n "/^$1=/{s///p;q;}" <<<"$output")
}

# member ITEM LIST: ITEM is one of the comma separated words of LIST.
member() {
  case ",$2," in
    *",$1,"*) return 0 ;;
    *) return 1 ;;
  esac
}

# absent ITEM LIST: the negation of member that fails a test when it is false (a bare `!` does not).
absent() {
  if member "$1" "$2"; then return 1; fi
  return 0
}

@test "init finds sshd, makes keys, and writes the requested config line first" {
  new_lab 'GatewayPorts clientspecified'
  [ -s "$d/client_key" ]
  [ -s "$d/host_key" ]
  first=$(sed 1q "$d/sshd_config")
  [ "$first" = 'GatewayPorts clientspecified' ]
  keytype=$(cut -c1-11 "$d/authorized_keys")
  case $keytype in
    ssh-ed25519) ;;
    *) false ;;
  esac
}

@test "the probe refuses a dead port with status 2 and says why on stderr" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'p=$("$FWDPROBE" free); "$FWDPROBE" ask 127.0.0.1 "$p" x 2>&1 >/dev/null; echo "rc=$? port=$p"'
  [ "$status" -eq 0 ]
  port=${output##*port=}
  [ "$output" = "fwdprobe: connect 127.0.0.1 port $port: Connection refused
rc=2 port=$port" ]
}

@test "-L carries bytes to the target and sshd confirms a direct-tcpip channel" {
  new_lab
  run_lab "$LAB" local "$d" live
  [ "$status" -eq 0 ]
  has_line 'forward=echo:hello'
  has_line 'openfailed=none'
  grep -q 'confirm direct-tcpip' "$d/sshd.log"
}

@test "-L binds loopback by default, the wildcard for *, and one family for 127.0.0.1" {
  new_lab
  run_lab "$LAB" local "$d" live
  [ "$status" -eq 0 ]
  field listen
  listen=$value
  member 127.0.0.1 "$listen"
  absent 0.0.0.0 "$listen"
  run_lab "$LAB" local "$d" live '*'
  [ "$status" -eq 0 ]
  has_line 'forward=echo:hello'
  field listen
  listen=$value
  member 0.0.0.0 "$listen"
  run_lab "$LAB" local "$d" live 127.0.0.1
  [ "$status" -eq 0 ]
  field listen
  [ "$value" = 127.0.0.1 ]
}

@test "-L to a dead target: the local connect succeeds, then the forward closes with connect failed" {
  new_lab
  run_lab "$LAB" local "$d" dead
  [ "$status" -eq 0 ]
  # the client's accept() succeeded, so the probe connected; the failure arrives as EOF
  has_line 'forward=EOF'
  field openfailed
  case $value in
    "connect failed"*) ;;
    *) false ;;
  esac
  # ssh ends every log line with CR LF, even when stderr is a file
  crs=$(tr -cd '\r' <"$d/ssh.log")
  [ -n "$crs" ]
}

@test "-R with port 0 allocates a server port, bound to loopback when GatewayPorts is no" {
  new_lab 'GatewayPorts no'
  run_shown "$LAB" remote "$d"
  [ "$status" -eq 0 ]
  has_line 'forward=echo:hello'
  has_line 'overridden=no'
  field serverlisten
  listen=$value
  member 127.0.0.1 "$listen"
  absent 0.0.0.0 "$listen"
  # a wildcard request is silently ignored by GatewayPorts no
  new_lab 'GatewayPorts no'
  run_shown "$LAB" remote "$d" '*'
  [ "$status" -eq 0 ]
  has_line 'forward=echo:hello'
  field serverlisten
  listen=$value
  absent 0.0.0.0 "$listen"
  new_lab 'GatewayPorts no'
  run_shown "$LAB" remote "$d" 127.0.0.1
  [ "$status" -eq 0 ]
  field serverlisten
  [ "$value" = 127.0.0.1 ]
}

@test "GatewayPorts yes forces the wildcard even for an explicit 127.0.0.1 and says so" {
  new_lab 'GatewayPorts yes'
  run_shown "$LAB" remote "$d"
  [ "$status" -eq 0 ]
  field serverlisten
  member 0.0.0.0 "$value"
  has_line 'overridden=yes'
  new_lab 'GatewayPorts yes'
  run_shown "$LAB" remote "$d" 127.0.0.1
  [ "$status" -eq 0 ]
  field serverlisten
  member 0.0.0.0 "$value"
  has_line 'overridden=yes'
  new_lab 'GatewayPorts yes'
  run_shown "$LAB" remote "$d" '*'
  [ "$status" -eq 0 ]
  field serverlisten
  member 0.0.0.0 "$value"
  has_line 'overridden=no'
}

@test "GatewayPorts clientspecified honors the client's address" {
  new_lab 'GatewayPorts clientspecified'
  run_shown "$LAB" remote "$d"
  [ "$status" -eq 0 ]
  field serverlisten
  absent 0.0.0.0 "$value"
  new_lab 'GatewayPorts clientspecified'
  run_shown "$LAB" remote "$d" 127.0.0.1
  [ "$status" -eq 0 ]
  field serverlisten
  [ "$value" = 127.0.0.1 ]
  new_lab 'GatewayPorts clientspecified'
  run_shown "$LAB" remote "$d" '*'
  [ "$status" -eq 0 ]
  field serverlisten
  member 0.0.0.0 "$value"
}

@test "-R that the server refuses prints a warning and does not abort ssh" {
  new_lab 'AllowTcpForwarding local'
  run_lab "$LAB" remotedeny "$d"
  [ "$status" -eq 0 ]
  [ "$output" = 'Warning: remote port forwarding failed for listen port 0' ]
}

@test "AllowTcpForwarding and DisableForwarding gate -L as the man page says" {
  for cfg in 'AllowTcpForwarding no' 'AllowTcpForwarding remote' 'DisableForwarding yes'; do
    new_lab "$cfg"
    run_lab "$LAB" local "$d" live
    [ "$status" -eq 0 ]
    has_line 'forward=EOF'
    has_line 'openfailed=administratively prohibited: open failed'
  done
  new_lab 'AllowTcpForwarding local'
  run_lab "$LAB" local "$d" live
  [ "$status" -eq 0 ]
  has_line 'forward=echo:hello'
}

@test "PermitOpen allows only the listed destinations" {
  new_lab 'PermitOpen 127.0.0.1:1'
  run_lab "$LAB" local "$d" live
  [ "$status" -eq 0 ]
  has_line 'forward=EOF'
  new_lab 'PermitOpen none'
  run_lab "$LAB" local "$d" live
  [ "$status" -eq 0 ]
  has_line 'forward=EOF'
  new_lab 'PermitOpen 127.0.0.1:*'
  run_lab "$LAB" local "$d" live
  [ "$status" -eq 0 ]
  has_line 'forward=echo:hello'
}

@test "authorized_keys restrict, no-port-forwarding, and permitopen limit -L per key" {
  # shellcheck disable=SC2089,SC2090 # the double quotes are part of the authorized_keys option syntax
  for opts in 'restrict' 'no-port-forwarding' 'permitopen="127.0.0.1:1"'; do
    LAB_KEY_OPTIONS=$opts
    export LAB_KEY_OPTIONS
    new_lab
    run_lab "$LAB" local "$d" live
    [ "$status" -eq 0 ]
    has_line 'forward=EOF'
    has_line 'openfailed=administratively prohibited: open failed'
  done
  LAB_KEY_OPTIONS='restrict,port-forwarding'
  export LAB_KEY_OPTIONS
  new_lab
  unset LAB_KEY_OPTIONS
  run_lab "$LAB" local "$d" live
  [ "$status" -eq 0 ]
  has_line 'forward=echo:hello'
}

@test "-D speaks SOCKS5 and SOCKS4A CONNECT only, and never sends a SOCKS error reply" {
  new_lab
  run_lab "$LAB" socks "$d"
  [ "$status" -eq 0 ]
  field target-port-hex
  hex=$value
  # The SOCKS5 reply's BND.PORT is the destination port from OpenSSH 10.3 (the SOCKS parser rewrite); earlier
  # releases always send port 0, which RFC 1928 clients ignore for CONNECT anyway
  bnd=0000
  if ssh_at_least 10 3; then
    bnd=$hex
  fi
  expected="target-port-hex=$hex
socks5-domain:
method=0500
reply=0500000100000000$bnd
echo:hello
socks4a:
reply=005a000000000000
echo:hello
socks5-dead-destination:
method=0500
EOF
socks5-bind:
closed
socks5-udp:
closed"
  [ "$output" = "$expected" ]
}

@test "-R with no destination makes the server side a SOCKS proxy that exits from the client" {
  new_lab
  run_shown "$LAB" rdynamic "$d"
  [ "$status" -eq 0 ]
  hex=$(printf '%s\n' "$output" | sed -n 's/^reply=0500000100000000//p')
  [ "${#hex}" -eq 4 ]
  expected="method=0500
reply=0500000100000000$hex
echo:hello"
  [ "$output" = "$expected" ]
}

@test "-W forwards stdin and stdout to the target through the channel" {
  new_lab
  run_lab "$LAB" stdio "$d"
  [ "$status" -eq 0 ]
  [ "$output" = 'echo:hi' ]
}

@test "ExitOnForwardFailure=yes exits 255 when the local port is taken; no keeps ssh running" {
  new_lab
  run_lab "$LAB" exitfail "$d" yes
  [ "$status" -eq 0 ]
  [ "$output" = 'ssh=exited status=255' ]
  new_lab
  run_lab "$LAB" exitfail "$d" no
  [ "$status" -eq 0 ]
  [ "$output" = 'ssh=running' ]
}

@test "a running master gains and loses forwards with -O forward and -O cancel" {
  new_lab
  run_lab "$LAB" mux "$d"
  [ "$status" -eq 0 ]
  expected='before=refused
after-forward=echo:hello
after-cancel=refused
rforward-port-numeric=yes
rforward=echo:hello'
  [ "$output" = "$expected" ]
}

@test "-L from a Unix socket works and the socket is created with mode 0600" {
  new_lab
  run_lab "$LAB" unix "$d"
  [ "$status" -eq 0 ]
  [ "$output" = 'forward=echo:hello
mode=srw-------' ]
}

@test "ssh advertises a 2 MiB channel window and 32 KiB packets" {
  new_lab
  run_lab "$LAB" window "$d"
  [ "$status" -eq 0 ]
  [ "$output" = 'forward=echo:hello
rwindow 2097152 rmax 32768' ]
}

@test "SIGTERM stops an ssh -N tunnel with status 0 and no killed message" {
  new_lab
  run_lab "$LAB" killed "$d"
  [ "$status" -eq 0 ]
  [ "$output" = 'wait-status=0
killed-message=no' ]
}

@test "ssh -G shows how -L, -R, -D, and -w are parsed, with no server" {
  run_lab_c 'ssh -G -F /dev/null -L 8080:db:5432 -R 0:localhost:22 -D 1080 -w 0:1 example.invalid'
  [ "$status" -eq 0 ]
  has_line 'dynamicforward 1080'
  has_line 'tunnel point-to-point'
  has_line 'tunneldevice 0:1'
  case $output in
    *'localforward 8080 [db]:5432'* | *'localforward 8080 db:5432'*) ;;
    *) false ;;
  esac
  case $output in
    *'remoteforward 0 [localhost]:22'* | *'remoteforward 0 localhost:22'*) ;;
    *) false ;;
  esac
}

@test "ssh -W implies ExitOnForwardFailure and ClearAllForwardings" {
  run_lab_c 'ssh -G -F /dev/null -W db:5432 example.invalid'
  [ "$status" -eq 0 ]
  has_line 'exitonforwardfailure yes'
  has_line 'clearallforwardings yes'
}

@test "a -L with too few fields is a hard error before any connection" {
  run_lab_c 'ssh -G -F /dev/null -L 8080:db example.invalid'
  [ "$status" -eq 255 ]
  case $output in
    *"Bad local forwarding specification '8080:db'"*) ;;
    *) false ;;
  esac
}

@test "TCPKeepAlive all is accepted by new ssh and rejected by old ssh" {
  run_lab_c 'ssh -G -F /dev/null -o TCPKeepAlive=all example.invalid'
  # OpenSSH 10.6 added "all" (keepalives on forwarding sockets too, bz3921); older clients know only yes and no
  if ssh_at_least 10 6; then
    [ "$status" -eq 0 ]
    has_line 'tcpkeepalive all'
  else
    [ "$status" -eq 255 ]
    # ssh ends the message with CR LF, so compare without the carriage return
    [ "${output%$'\r'}" = 'command-line line 0: unsupported option "all".' ]
  fi
}
