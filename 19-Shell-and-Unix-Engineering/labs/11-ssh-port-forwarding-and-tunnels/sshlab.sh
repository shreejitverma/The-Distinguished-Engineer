#!/bin/sh
# sshlab: run real ssh against a real sshd (started per connection with `sshd -i` through
# ProxyCommand, so no listening sshd and no fixed port) and report what each forwarding does.
# Usage: sshlab.sh MODE DIR [ARG...]      FWDPROBE must name the compiled fwdprobe helper.
#   init DIR [SSHD_CONFIG_LINE...]   create keys and an sshd_config in DIR
#   local DIR live|dead [BIND]       -L forward; probe through it
#   remote DIR [BIND]                -R forward on port 0; probe the allocated port
#   rdynamic DIR                     -R PORT with no destination (SOCKS on the server side)
#   socks DIR                        -D forward; SOCKS5, SOCKS4A, a dead destination, BIND, UDP
#   stdio DIR                        -W forward over stdin and stdout
#   exitfail DIR yes|no              -L onto a port that is taken, with ExitOnForwardFailure
#   mux DIR                          add and cancel a forward on a running master with -O
#   unix DIR                         -L from a Unix socket to a TCP port; show the socket mode
#   window DIR                       show the channel window and packet size ssh advertises
#   remotedeny DIR                   -R that the server refuses; show the client warning
#   killed DIR                       stop an ssh -N tunnel with SIGTERM; show the wait status
set -eu

probe=${FWDPROBE:?FWDPROBE must name the fwdprobe binary}
ssh_pid=
target_pid=

find_sshd() {
  if [ -n "${SSHD:-}" ]; then
    printf '%s\n' "$SSHD"
    return 0
  fi
  found=$(command -v sshd 2>/dev/null || true)
  for cand in "$found" /usr/sbin/sshd /usr/local/sbin/sshd /opt/homebrew/sbin/sshd; do
    if [ -n "$cand" ] && [ -x "$cand" ]; then
      printf '%s\n' "$cand"
      return 0
    fi
  done
  echo "sshlab: no sshd found (set SSHD)" >&2
  return 1
}

cleanup() {
  for p in "$ssh_pid" "$target_pid"; do
    if [ -n "$p" ]; then
      kill "$p" 2>/dev/null || true
      { wait "$p"; } 2>/dev/null || true
    fi
  done
  ssh_pid=
  target_pid=
}
trap cleanup EXIT

# wait_for FILE REGEX SECONDS: succeed once FILE has a line matching REGEX.
wait_for() {
  tries=$(($3 * 10))
  while [ "$tries" -gt 0 ]; do
    if grep -q -e "$2" "$1" 2>/dev/null; then return 0; fi
    sleep 0.1
    tries=$((tries - 1))
  done
  echo "sshlab: timed out waiting for /$2/ in $1" >&2
  return 1
}

# run_ssh DIR ARG...: ssh to the in-process sshd; ARG are ssh options and forwards.
run_ssh() {
  dir=$1
  shift
  sshd=$(find_sshd)
  exec ssh -F /dev/null -v \
    -o "ProxyCommand=$sshd -i -f $dir/sshd_config -E $dir/sshd.log" \
    -o "IdentityFile=$dir/client_key" -o IdentitiesOnly=yes \
    -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no \
    -o BatchMode=yes -o ForwardAgent=no "$@" lab-host
}

# start_ssh DIR ARG...: run_ssh in the background; sets ssh_pid; the log is DIR/ssh.log.
# run_ssh ends in exec, so ssh_pid is ssh itself in every shell. A background command with a
# redirection that does not exec leaves yash with a forked shell that waits for the command, so
# $! names that shell and killing it orphans the command, which keeps the caller's stderr open.
# The log is emptied here, before the fork: the background job's own `>` truncates only once it is
# scheduled, and until then a caller polling the log would read the previous run's lines.
start_ssh() {
  dir=$1
  shift
  : >"$dir/ssh.log"
  run_ssh "$dir" "$@" >"$dir/ssh.log" 2>&1 &
  ssh_pid=$!
}

# start_target DIR COUNT live|dead: sets T to a port; live answers COUNT lines, dead refuses.
start_target() {
  if [ "$3" = live ]; then
    # exec, so target_pid is the probe and not a yash subshell that waits for it, and the port file
    # is emptied before the fork so a stale port from the previous run is never read (see start_ssh)
    : >"$1/target.out"
    { exec "$probe" serve "$2"; } >"$1/target.out" &
    target_pid=$!
    wait_for "$1/target.out" '^[0-9][0-9]*$' 10
    T=$(sed 1q "$1/target.out")
  else
    T=$("$probe" free)
  fi
}

# ssh logs "Local forwarding listening on ADDR" before it binds ADDR, and a default or wildcard -L
# binds an IPv6 and an IPv4 socket (IPv6 first in the matrix images), so a probe sent at the first such
# line can find 127.0.0.1 not yet listening. "Entering interactive session" is logged by client_loop,
# which ssh_session2 calls only after ssh_init_forwarding has set up every listener.
FORWARDS_READY='Entering interactive session'

listen_addrs() { # FILE: the addresses the file says were bound, sorted and comma joined
  sed -n 's/.*Local forwarding listening on \([^ ]*\) port.*/\1/p' "$1" | sort -u | tr '\n' ',' | sed 's/,$//'
}

cmd_init() {
  dir=$1
  shift
  find_sshd >/dev/null
  ssh-keygen -q -t ed25519 -N '' -C lab -f "$dir/client_key"
  ssh-keygen -q -t ed25519 -N '' -C lab -f "$dir/host_key"
  if [ -n "${LAB_KEY_OPTIONS:-}" ]; then
    {
      printf '%s ' "$LAB_KEY_OPTIONS"
      cat "$dir/client_key.pub"
    } >"$dir/authorized_keys"
  else
    cp "$dir/client_key.pub" "$dir/authorized_keys"
  fi
  {
    for line in ${1+"$@"}; do printf '%s\n' "$line"; done
    printf '%s\n' "HostKey $dir/host_key" "AuthorizedKeysFile $dir/authorized_keys" \
      "PidFile none" "UsePAM no" "StrictModes no" "PasswordAuthentication no" \
      "KbdInteractiveAuthentication no" "LogLevel DEBUG1"
  } >"$dir/sshd_config"
  : >"$dir/sshd.log"
  echo "init=ok"
}

cmd_local() { # DIR live|dead [BIND]
  dir=$1
  bind=${3-}
  start_target "$dir" 1 "$2"
  port=$("$probe" free)
  start_ssh "$dir" -N -L "${bind:+$bind:}$port:127.0.0.1:$T"
  wait_for "$dir/ssh.log" "$FORWARDS_READY" 20
  reply=$("$probe" ask 127.0.0.1 "$port" hello) || true
  if [ "$reply" = EOF ]; then wait_for "$dir/ssh.log" 'open failed' 10; fi
  failed=$(sed -n 's/.*open failed: //p' "$dir/ssh.log" | tr -d '\r' | sed 1q)
  echo "forward=$reply"
  listen=$(listen_addrs "$dir/ssh.log")
  echo "listen=$listen"
  echo "openfailed=${failed:-none}"
}

cmd_remote() { # DIR [BIND]
  dir=$1
  bind=${2-}
  start_target "$dir" 1 live
  start_ssh "$dir" -N -R "${bind:+$bind:}0:127.0.0.1:$T"
  wait_for "$dir/ssh.log" 'Allocated port [0-9]* for remote forward' 20
  allocated=$(sed -n 's/.*Allocated port \([0-9]*\) for remote forward.*/\1/p' "$dir/ssh.log")
  reply=$("$probe" ask 127.0.0.1 "$allocated" hello) || true
  overridden=no
  if grep -q 'overridden by server GatewayPorts' "$dir/ssh.log"; then overridden=yes; fi
  echo "forward=$reply"
  serverlisten=$(listen_addrs "$dir/sshd.log")
  echo "serverlisten=$serverlisten"
  echo "overridden=$overridden"
}

cmd_rdynamic() { # DIR
  dir=$1
  start_target "$dir" 1 live
  start_ssh "$dir" -N -R 0
  wait_for "$dir/ssh.log" 'Allocated port [0-9]* for remote forward' 20
  allocated=$(sed -n 's/.*Allocated port \([0-9]*\) for remote forward.*/\1/p' "$dir/ssh.log")
  # The SOCKS client runs on the "server" side; the connection leaves from the ssh client.
  "$probe" socks5 127.0.0.1 "$allocated" 127.0.0.1 "$T" hello || true
}

cmd_socks() { # DIR
  dir=$1
  start_target "$dir" 2 live
  dead=$("$probe" free)
  port=$("$probe" free)
  printf 'target-port-hex=%04x\n' "$T"
  start_ssh "$dir" -N -D "127.0.0.1:$port"
  wait_for "$dir/ssh.log" "$FORWARDS_READY" 20
  echo "socks5-domain:"
  "$probe" socks5 127.0.0.1 "$port" localhost "$T" hello || true
  echo "socks4a:"
  "$probe" socks4a 127.0.0.1 "$port" localhost "$T" hello || true
  echo "socks5-dead-destination:"
  "$probe" socks5 127.0.0.1 "$port" 127.0.0.1 "$dead" hello || true
  echo "socks5-bind:"
  "$probe" socks5cmd 127.0.0.1 "$port" 2 || true
  echo "socks5-udp:"
  "$probe" socks5cmd 127.0.0.1 "$port" 3 || true
}

cmd_stdio() { # DIR
  dir=$1
  start_target "$dir" 1 live
  sshd=$(find_sshd)
  # -W runs in the foreground; the target closes after one line, which ends ssh.
  printf 'hi\n' | ssh -F /dev/null -W "127.0.0.1:$T" \
    -o "ProxyCommand=$sshd -i -f $dir/sshd_config -E $dir/sshd.log" \
    -o "IdentityFile=$dir/client_key" -o IdentitiesOnly=yes \
    -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -o BatchMode=yes -o LogLevel=ERROR lab-host
}

cmd_exitfail() { # DIR yes|no
  dir=$1
  start_target "$dir" 1 live # holds the local port we then try to forward from
  start_ssh "$dir" -N -o "ExitOnForwardFailure=$2" -L "127.0.0.1:$T:127.0.0.1:$T"
  wait_for "$dir/ssh.log" 'Could not request local forwarding' 20
  sleep 1
  if kill -0 "$ssh_pid" 2>/dev/null; then
    echo "ssh=running"
  else
    rc=0
    { wait "$ssh_pid"; } 2>/dev/null || rc=$?
    ssh_pid=
    echo "ssh=exited status=$rc"
  fi
}

cmd_mux() { # DIR
  dir=$1
  start_target "$dir" 2 live
  port=$("$probe" free)
  cd "$dir"
  start_ssh "$dir" -M -S ctl -N
  wait_for "$dir/ssh.log" 'Entering interactive session' 20
  before=$("$probe" ask 127.0.0.1 "$port" hello) || before=refused
  ssh -F /dev/null -S ctl -O forward -L "127.0.0.1:$port:127.0.0.1:$T" lab-host 2>"$dir/mux.err"
  added=$("$probe" ask 127.0.0.1 "$port" hello) || added=refused
  ssh -F /dev/null -S ctl -O cancel -L "127.0.0.1:$port:127.0.0.1:$T" lab-host 2>>"$dir/mux.err"
  after=$("$probe" ask 127.0.0.1 "$port" hello) || after=refused
  rport=$(ssh -F /dev/null -S ctl -O forward -R "0:127.0.0.1:$T" lab-host 2>>"$dir/mux.err")
  rreply=$("$probe" ask 127.0.0.1 "$rport" hello) || rreply=refused
  ssh -F /dev/null -S ctl -O exit lab-host 2>>"$dir/mux.err"
  # Reap the master and the target (it has served its two connections) before printing: macOS
  # bash 3.2 does not retry a builtin's write that a SIGCHLD interrupts, and once failed with
  # "echo: write error: Interrupted system call" when the master exited during the echo below.
  { wait "$ssh_pid"; } 2>/dev/null || true
  { wait "$target_pid"; } 2>/dev/null || true
  ssh_pid=
  target_pid=
  rport_ok=yes
  case $rport in
    "" | *[!0-9]*) rport_ok=no ;;
    *) ;;
  esac
  echo "before=$before"
  echo "after-forward=$added"
  echo "after-cancel=$after"
  echo "rforward-port-numeric=$rport_ok"
  echo "rforward=$rreply"
}

cmd_unix() { # DIR
  dir=$1
  start_target "$dir" 1 live
  cd "$dir"
  start_ssh "$dir" -N -L "./fwd.sock:127.0.0.1:$T"
  wait_for "$dir/ssh.log" 'Local forwarding listening on path' 20
  # shellcheck disable=SC2012 # the symbolic mode string is the point; find prints no such string
  mode=$(ls -ld fwd.sock | cut -c1-10)
  reply=$("$probe" askunix fwd.sock hello) || true
  echo "forward=$reply"
  echo "mode=$mode"
}

cmd_window() { # DIR
  dir=$1
  start_target "$dir" 1 live
  port=$("$probe" free)
  start_ssh "$dir" -v -N -L "$port:127.0.0.1:$T"
  wait_for "$dir/ssh.log" "$FORWARDS_READY" 20
  reply=$("$probe" ask 127.0.0.1 "$port" hello) || true
  wait_for "$dir/ssh.log" 'open confirm' 10
  echo "forward=$reply"
  sed -n 's/.*open confirm \(rwindow [0-9]* rmax [0-9]*\).*/\1/p' "$dir/ssh.log" | sed 1q
}

cmd_killed() { # DIR
  dir=$1
  start_target "$dir" 1 live
  port=$("$probe" free)
  start_ssh "$dir" -N -L "$port:127.0.0.1:$T"
  wait_for "$dir/ssh.log" 'Entering interactive session' 20
  sleep 1 # the client installs its SIGTERM handler just after that message
  kill -TERM "$ssh_pid"
  rc=0
  { wait "$ssh_pid"; } 2>/dev/null || rc=$?
  ssh_pid=
  echo "wait-status=$rc"
  killed=no
  if grep -q 'Killed by signal' "$dir/ssh.log"; then killed=yes; fi
  echo "killed-message=$killed"
}

cmd_remotedeny() { # DIR
  dir=$1
  start_target "$dir" 1 live
  start_ssh "$dir" -N -R "0:127.0.0.1:$T"
  wait_for "$dir/ssh.log" 'remote port forwarding failed' 20
  sed -n 's/.*\(Warning: remote port forwarding failed for listen port [0-9]*\).*/\1/p' "$dir/ssh.log" | sed 1q
}

mode=${1:?usage: sshlab.sh MODE DIR [ARG...]}
shift
case $mode in
  init) cmd_init "$@" ;;
  local) cmd_local "$@" ;;
  remote) cmd_remote "$@" ;;
  rdynamic) cmd_rdynamic "$@" ;;
  socks) cmd_socks "$@" ;;
  stdio) cmd_stdio "$@" ;;
  exitfail) cmd_exitfail "$@" ;;
  mux) cmd_mux "$@" ;;
  unix) cmd_unix "$@" ;;
  window) cmd_window "$@" ;;
  remotedeny) cmd_remotedeny "$@" ;;
  killed) cmd_killed "$@" ;;
  *)
    echo "sshlab: unknown mode: $mode" >&2
    exit 2
    ;;
esac
