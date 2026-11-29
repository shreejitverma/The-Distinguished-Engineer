#!/usr/bin/env bats
# shellcheck disable=SC2016 # the code strings belong to the shell under test
# Tests for the "ssh-agent and Forwarding" lab.
# agentlab.c is a toy agent, client and relay that speak the RFC 9987 framing, so every test runs
# without OpenSSH; agent-env.sh and ensure-demo.sh are the shell code that finds or starts an agent.
# Sockets use names relative to the test directory so a long $TMPDIR cannot exceed sun_path.

setup() {
  load ../lib/lab
  LAB_DIR=$BATS_TEST_DIRNAME
  export AGENTLAB="$BATS_TEST_TMPDIR/agentlab"
  "${CC:-cc}" -std=c99 -D_GNU_SOURCE -Wall -Wextra -Werror -O0 -o "$AGENTLAB" "$LAB_DIR/agentlab.c"
  cd "$BATS_TEST_TMPDIR" || return 1
  DEMO=$LAB_DIR/ensure-demo.sh
}

teardown() {
  local f pid
  chmod -R u+rwx "$BATS_TEST_TMPDIR" 2>/dev/null || true
  for f in "$BATS_TEST_TMPDIR"/*.pid "$BATS_TEST_TMPDIR"/*/*.pid; do
    [ -f "$f" ] || continue
    if read -r pid <"$f"; then
      kill "$pid" 2>/dev/null || true
    fi
  done
  return 0
}

@test "sun_path is 104 bytes on macOS and 108 on Linux" {
  run_lab_c '"$AGENTLAB" sunpath'
  [ "$status" -eq 0 ]
  case $(uname -s) in
    Darwin) [ "$output" = 104 ] ;;
    Linux) [ "$output" = 108 ] ;;
    *) false ;;
  esac
}

@test "a socket path of sun_path bytes or more is refused, one byte shorter is accepted" {
  run_lab_c '"$AGENTLAB" sunpath'
  max=$((output - 1))
  long=$(awk -v n="$max" 'BEGIN { s = ""; while (length(s) < n + 1) s = s "x"; print s }')
  fits=$(awk -v n="$max" 'BEGIN { s = ""; while (length(s) < n) s = s "y"; print s }')
  [ "${#long}" -eq $((max + 1)) ]
  [ "${#fits}" -eq "$max" ]
  run_lab_c '"$AGENTLAB" agent -t 60 -p long.pid -a "$1"' sh "$long"
  [ "$status" -eq 2 ]
  case $output in
    *"too long for Unix domain socket (max $max bytes)"*) ;;
    *) false ;;
  esac
  [ ! -e long.pid ]
  run_lab_c '"$AGENTLAB" agent -t 60 -p fits.pid -a "$1" >/dev/null && [ -S "$1" ] && echo bound' sh "$fits"
  [ "$status" -eq 0 ]
  [ "$output" = bound ]
}

@test "agent -s prints the three Bourne-shell lines that ssh-agent -s prints" {
  run_lab_c '"$AGENTLAB" agent -s -t 60 -p a.pid -a s'
  [ "$status" -eq 0 ]
  pid=$(cat a.pid)
  expected="SSH_AUTH_SOCK=s; export SSH_AUTH_SOCK;
SSH_AGENT_PID=$pid; export SSH_AGENT_PID;
echo Agent pid $pid;"
  [ "$output" = "$expected" ]
  kill -0 "$pid"
}

@test "agent -c prints setenv lines, and killing the printed pid stops the agent and removes its socket" {
  run_lab_c '"$AGENTLAB" agent -c -t 60 -p a.pid -a s'
  [ "$status" -eq 0 ]
  pid=$(cat a.pid)
  expected="setenv SSH_AUTH_SOCK s;
setenv SSH_AGENT_PID $pid;
echo Agent pid $pid;"
  [ "$output" = "$expected" ]
  printed=$(printf '%s\n' "$output" | sed -n 's/^setenv SSH_AGENT_PID \([0-9]*\);$/\1/p')
  [ "$printed" = "$pid" ]
  run_lab_c 'kill "$1"
    i=0
    while [ "$i" -lt 50 ]; do
      "$AGENTLAB" client s list >/dev/null 2>&1
      [ $? -eq 2 ] && break
      i=$((i + 1))
      sleep 0.1
    done
    "$AGENTLAB" client s list; echo "rc=$?"' sh "$pid"
  [ "$status" -eq 0 ]
  [ "$output" = "Error connecting to agent: No such file or directory
rc=2" ]
}

@test "the socket is created 0600 even under umask 000" {
  run_lab_c 'umask 000; "$AGENTLAB" agent -t 60 -p a.pid -a s >/dev/null && "$AGENTLAB" mode s'
  [ "$status" -eq 0 ]
  [ "$output" = "socket 600" ]
}

@test "an empty agent exits 1 and a loaded agent exits 0, like ssh-add -l" {
  run_lab_c '"$AGENTLAB" agent -t 60 -p a.pid -a s >/dev/null
    "$AGENTLAB" client s list; echo "rc=$?"
    "$AGENTLAB" client s add alice
    "$AGENTLAB" client s list; echo "rc=$?"'
  [ "$status" -eq 0 ]
  expected="The agent has no identities.
rc=1
success
alice
rc=0"
  [ "$output" = "$expected" ]
}

@test "an unreachable agent exits 2, and the message says why" {
  run_lab_c '"$AGENTLAB" client "" list; echo "rc=$?"
    "$AGENTLAB" client nosuch.sock list; echo "rc=$?"'
  [ "$status" -eq 0 ]
  expected="Could not open a connection to your authentication agent.
rc=2
Error connecting to agent: No such file or directory
rc=2"
  [ "$output" = "$expected" ]
}

@test "a killed agent leaves its socket file behind and the next client is refused" {
  run_lab_c '"$AGENTLAB" agent -t 60 -p a.pid -a s >/dev/null
    read -r pid <a.pid
    kill -KILL "$pid"
    i=0
    while [ "$i" -lt 50 ]; do
      "$AGENTLAB" client s list >/dev/null 2>&1
      [ $? -eq 2 ] && break
      i=$((i + 1))
      sleep 0.1
    done
    [ -S s ] && echo "file=socket"
    "$AGENTLAB" client s list; echo "rc=$?"'
  [ "$status" -eq 0 ]
  expected="file=socket
Error connecting to agent: Connection refused
rc=2"
  [ "$output" = "$expected" ]
}

@test "connecting needs write permission on the socket file" {
  uid=$(id -u)
  [ "$uid" -ne 0 ]
  run_lab_c '"$AGENTLAB" agent -t 60 -p a.pid -a s >/dev/null
    chmod 0400 s; "$AGENTLAB" client s list; echo "rc=$?"
    chmod 0600 s; "$AGENTLAB" client s list; echo "rc=$?"'
  [ "$status" -eq 0 ]
  expected="Error connecting to agent: Permission denied
rc=2
The agent has no identities.
rc=1"
  [ "$output" = "$expected" ]
}

@test "search permission on the parent directory also guards the socket" {
  uid=$(id -u)
  [ "$uid" -ne 0 ]
  run_lab_c 'mkdir d && "$AGENTLAB" agent -t 60 -p a.pid -a d/s >/dev/null
    chmod 000 d; "$AGENTLAB" client d/s list; echo "rc=$?"
    chmod 700 d; "$AGENTLAB" client d/s list; echo "rc=$?"'
  [ "$status" -eq 0 ]
  expected="Error connecting to agent: Permission denied
rc=2
The agent has no identities.
rc=1"
  [ "$output" = "$expected" ]
}

@test "locking hides every key, refuses changes, and unlocks only with the same passphrase" {
  run_lab_c '"$AGENTLAB" agent -t 60 -p a.pid -a s >/dev/null
    "$AGENTLAB" client s add alice
    "$AGENTLAB" client s lock ""
    "$AGENTLAB" client s lock pw
    "$AGENTLAB" client s lock pw
    "$AGENTLAB" client s list; echo "rc=$?"
    "$AGENTLAB" client s add bob
    "$AGENTLAB" client s unlock wrong
    "$AGENTLAB" client s unlock pw
    "$AGENTLAB" client s unlock pw
    "$AGENTLAB" client s list; echo "rc=$?"'
  [ "$status" -eq 0 ]
  expected="success
failure type=5
success
failure type=5
The agent has no identities.
rc=1
failure type=5
failure type=5
success
failure type=5
alice
rc=0"
  [ "$output" = "$expected" ]
}

@test "SIGUSR1 removes every key and the agent keeps serving" {
  run_lab_c '"$AGENTLAB" agent -t 60 -p a.pid -a s >/dev/null
    "$AGENTLAB" client s add alice
    "$AGENTLAB" client s list; echo "rc=$?"
    read -r pid <a.pid
    kill -USR1 "$pid"
    "$AGENTLAB" client s list; echo "rc=$?"
    "$AGENTLAB" client s add bob
    "$AGENTLAB" client s list; echo "rc=$?"'
  [ "$status" -eq 0 ]
  expected="success
alice
rc=0
The agent has no identities.
rc=1
success
bob
rc=0"
  [ "$output" = "$expected" ]
}

@test "a message of 262144 bytes is answered and one of 262145 bytes closes the connection" {
  run_lab_c '"$AGENTLAB" agent -t 60 -p a.pid -a s >/dev/null
    "$AGENTLAB" client s big 262144
    "$AGENTLAB" client s big 262145
    "$AGENTLAB" client s list; echo "rc=$?"'
  [ "$status" -eq 0 ]
  expected="reply type=5
closed
The agent has no identities.
rc=1"
  [ "$output" = "$expected" ]
}

@test "unknown types and unknown extensions get SSH_AGENT_FAILURE, query lists extensions" {
  run_lab_c '"$AGENTLAB" agent -t 60 -p a.pid -a s >/dev/null
    "$AGENTLAB" client s raw 00000001fe
    "$AGENTLAB" client s ext nosuch@example.invalid
    "$AGENTLAB" client s ext query'
  [ "$status" -eq 0 ]
  expected="reply type=5
failure type=5
extension-response"
  [ "$output" = "$expected" ]
}

@test "replies come back in request order when requests share one write" {
  run_lab_c '"$AGENTLAB" agent -t 60 -p a.pid -a s >/dev/null
    "$AGENTLAB" client s raw 000000010b00000001fe000000010b00000001fe'
  [ "$status" -eq 0 ]
  expected="reply type=12
reply type=5
reply type=12
reply type=5"
  [ "$output" = "$expected" ]
}

@test "behind a relay the agent sees the same uid but the relay's pid, not the client's" {
  run_lab_c '"$AGENTLAB" agent -t 60 -p a.pid -a s >/dev/null
    "$AGENTLAB" relay -t 60 -p r.pid r s
    "$AGENTLAB" client s peer
    "$AGENTLAB" client r peer'
  [ "$status" -eq 0 ]
  uid=$(id -u)
  relay_pid=$(cat r.pid)
  direct=$(printf '%s\n' "$output" | sed -n 1p)
  relayed=$(printf '%s\n' "$output" | sed -n 2p)
  [[ $direct =~ ^uid=${uid}\ pid=([0-9]+)\ self=([0-9]+)$ ]]
  [ "${BASH_REMATCH[1]}" = "${BASH_REMATCH[2]}" ]
  [[ $relayed =~ ^uid=${uid}\ pid=([0-9]+)\ self=([0-9]+)$ ]]
  [ "${BASH_REMATCH[1]}" = "$relay_pid" ]
  [ "${BASH_REMATCH[1]}" != "${BASH_REMATCH[2]}" ]
}

@test "through a relay a client can add, list and clear keys exactly as a local one can" {
  run_lab_c '"$AGENTLAB" agent -t 60 -p a.pid -a s >/dev/null
    "$AGENTLAB" relay -t 60 -p r.pid r s
    "$AGENTLAB" client r add bob
    "$AGENTLAB" client s list
    "$AGENTLAB" client r lock pw
    "$AGENTLAB" client s list; echo "rc=$?"
    "$AGENTLAB" client r unlock pw
    "$AGENTLAB" client r clear
    "$AGENTLAB" client s list; echo "rc=$?"'
  [ "$status" -eq 0 ]
  expected="success
bob
success
The agent has no identities.
rc=1
success
success
The agent has no identities.
rc=1"
  [ "$output" = "$expected" ]
}

@test "agent_status tells unset, missing, stale, empty and live agents apart" {
  mkdir work
  run_lab "$DEMO" status work
  [ "$status" -eq 0 ]
  expected="unset=unset
missing=dead
stale-file=socket
stale=dead
fresh=empty
loaded=live"
  [ "$output" = "$expected" ]
}

@test "agent_ensure starts an agent once, exports its environment and then reuses it" {
  mkdir work
  run_lab "$DEMO" ensure work
  [ "$status" -eq 0 ]
  expected="before=dead
after=empty
exported=1
reused=yes
stopped=yes"
  [ "$output" = "$expected" ]
}

@test "eval of the agent's output survives spaces in the path only when quoted, except in native zsh" {
  mkdir "work  dir"
  run_lab "$DEMO" quoting "work  dir"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) expected="quoted=intact
unquoted=intact" ;;
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) expected="quoted=intact
unquoted=changed" ;;
    *) false ;;
  esac
  [ "$output" = "$expected" ]
}

@test "ensure-demo.sh rejects an unknown mode" {
  mkdir work
  run_lab "$DEMO" nosuch work
  [ "$status" -eq 2 ]
  [ "$output" = "ensure-demo.sh: unknown mode nosuch" ]
}
