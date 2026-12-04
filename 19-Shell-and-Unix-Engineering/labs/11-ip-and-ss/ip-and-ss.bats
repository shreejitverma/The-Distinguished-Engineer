#!/usr/bin/env bats
# Tests for the ip and ss note.
# The fixture tests run on every host and every awk.
# The live tests need Linux with iproute2 (ss and ip): where iproute2 is missing (the matrix images
# do not install it yet) each live test is reported as skipped with the reason, never as a pass.
# On macOS the Linux-only tests assert that the Linux interfaces really are absent (no ss, no
# /proc/net/tcp), and one test shows the tools macOS has instead (lsof, route).

setup() {
  load ../lib/lab
  LAB_DIR="$BATS_TEST_DIRNAME"
  KERNEL=$(uname -s)
}

teardown() {
  if [ -n "${DEMO_PID-}" ]; then
    kill "$DEMO_PID" 2>/dev/null || true
    wait "$DEMO_PID" 2>/dev/null || true
  fi
}

# linux_only: return 0 on Linux with iproute2 and skip the test on Linux without it; on macOS check
# that the Linux interfaces are absent and return 1, so a test body can read `linux_only || return 0`;
# fail loudly on any other kernel.
linux_only() {
  case $KERNEL in
    Linux)
      # every live test calls ss or ip; BusyBox may provide an ip applet, but never ss
      command -v ss >/dev/null 2>&1 || skip "iproute2 is not installed here: the live tests need its ss and ip"
      return 0
      ;;
    Darwin)
      # errexit is off inside a function called from an || list, so test and exit explicitly
      if [ -e /proc/net/tcp ] || command -v ss >/dev/null 2>&1; then
        echo "macOS unexpectedly has /proc/net/tcp or ss" >&2
        exit 1
      fi
      return 1
      ;;
    *)
      echo "unexpected kernel $KERNEL" >&2
      exit 1
      ;;
  esac
}

# start_demo [BACKLOG PAYLOAD]: compile sockdemo and start it; sets PORT, CLOSED_PORT, DEMO_PID.
start_demo() {
  local cc=${CC:-cc}
  "$cc" -O1 -Wall -Wextra -Werror -o "$BATS_TEST_TMPDIR/sockdemo" "$LAB_DIR/sockdemo.c"
  "$BATS_TEST_TMPDIR/sockdemo" "${1:-5}" "${2:-100}" 40 >"$BATS_TEST_TMPDIR/demo.out" 3>&- </dev/null &
  DEMO_PID=$!
  lab_poll 10 grep -q ' ready$' "$BATS_TEST_TMPDIR/demo.out"
  PORT=$(sed -n 's/^port=\([0-9]*\) .*/\1/p' "$BATS_TEST_TMPDIR/demo.out")
  CLOSED_PORT=$(sed -n 's/.* closed=\([0-9]*\) .*/\1/p' "$BATS_TEST_TMPDIR/demo.out")
  [ -n "$PORT" ]
  [ -n "$CLOSED_PORT" ]
}

# wait_for_output EXPECTED SCRIPT [ARG...]: run a lab script until its output equals EXPECTED (5 s).
wait_for_output() {
  local expected=$1 tries=0
  shift
  while [ "$tries" -lt 10 ]; do
    run_lab "$@"
    if [ "$output" = "$expected" ]; then
      return 0
    fi
    tries=$((tries + 1))
    sleep 0.5
  done
  printf 'last output:\n%s\n' "$output" >&2
  return 1
}

# --- fixture tests: no sockets, every host, every awk ---

@test "proc-net-tcp.sh decodes states, little-endian addresses, ports and queue sizes" {
  run_lab "$LAB_DIR/proc-net-tcp.sh" "$LAB_DIR/fixture-proc-net-tcp.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "LISTEN 127.0.0.1:22 0.0.0.0:0 rx=3 tx=0
ESTAB 172.16.3.1:40012 172.16.3.3:6000 rx=0 tx=336
TIME-WAIT 127.0.0.1:8080 127.0.0.1:54321 rx=0 tx=0" ]
}

@test "proc-net-tcp.sh gives the same answer under every awk installed here" {
  local want got awk_cmd awks count=0
  awks=$(lab_awks)
  want=$("$LAB_DIR/proc-net-tcp.sh" "$LAB_DIR/fixture-proc-net-tcp.txt")
  while IFS= read -r awk_cmd; do
    got=$(AWK="$awk_cmd" "$LAB_DIR/proc-net-tcp.sh" "$LAB_DIR/fixture-proc-net-tcp.txt")
    [ "$got" = "$want" ]
    count=$((count + 1))
  done <<<"$awks"
  [ "$count" -ge 1 ]
}

@test "the fixture's address bytes are reversed: 0100007F is 127.0.0.1, not 1.0.0.127" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'sed -n 2p "$1" | awk "{ print \$2 }"' lab "$LAB_DIR/fixture-proc-net-tcp.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "0100007F:0016" ]
  run_lab "$LAB_DIR/proc-net-tcp.sh" "$LAB_DIR/fixture-proc-net-tcp.txt"
  [[ $output == "LISTEN 127.0.0.1:22 "* ]]
}

# --- macOS: the tools that exist instead ---

@test "on macOS lsof names the listener and route reaches loopback through lo0" {
  if [ "$KERNEL" = Linux ]; then
    # Linux has the iproute2 answer instead: ss -p names the listener (tested below).
    run_lab_c 'test -r /proc/net/tcp'
    [ "$status" -eq 0 ]
    return 0
  fi
  [ "$KERNEL" = Darwin ]
  start_demo
  run_lab_c 'command -v ss'
  [ "$status" -ne 0 ]
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'lsof -nP -iTCP:"$1" -sTCP:LISTEN' lab "$PORT"
  [ "$status" -eq 0 ]
  [[ $output == *"sockdemo"* ]]
  [[ $output == *"127.0.0.1:$PORT (LISTEN)"* ]]
  run_lab_c 'route -n get 127.0.0.1'
  [[ $output == *"interface: lo0"* ]]
}

# --- ss: live sockets (Linux) ---

@test "ss lists the listener with its accept queue and backlog" {
  linux_only || return 0
  start_demo 5 100
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'ss -H -t -l -n "sport = :$1"' lab "$PORT"
  [ "$status" -eq 0 ]
  [[ $output == "LISTEN "* ]]
  [[ $output == *"127.0.0.1:$PORT"* ]]
}

@test "over netlink Recv-Q and Send-Q mean accept queue and backlog on a listener and unread and unacked bytes elsewhere" {
  linux_only || return 0
  start_demo 5 100
  wait_for_output "ESTAB 0 0
ESTAB 100 0
LISTEN 1 5" "$LAB_DIR/sockq.sh" "$PORT"
}

@test "reading /proc/net/tcp instead (PROC_ROOT=/proc) loses the listener's backlog: Send-Q is 0" {
  linux_only || return 0
  start_demo 5 100
  PROC_ROOT=/proc wait_for_output "ESTAB 0 0
ESTAB 100 0
LISTEN 1 0" "$LAB_DIR/sockq.sh" "$PORT"
}

@test "without -a ss hides the listener, and it shows only the two connected server-side sockets" {
  linux_only || return 0
  start_demo 5 100
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'ss -H -t -n "sport = :$1" | awk "{ print \$1 }" | sort | uniq -c | awk "{ print \$1, \$2 }"' lab "$PORT"
  [ "$status" -eq 0 ]
  [ "$output" = "2 ESTAB" ]
}

@test "dport matches only the two client ends, and a parenthesised or-expression matches all four" {
  linux_only || return 0
  start_demo 5 100
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'ss -H -t -a -n "dport = :$1" | awk "END { print NR }"' lab "$PORT"
  [ "$output" = 2 ]
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'ss -H -t -n state established "( sport = :$1 or dport = :$1 )" | awk "END { print NR }"' lab "$PORT"
  [ "$output" = 4 ]
}

@test "the state keyword goes before the expression and takes the name listening" {
  linux_only || return 0
  start_demo 5 100
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'ss -H -t -n state listening "sport = :$1" | awk "END { print NR }"' lab "$PORT"
  [ "$output" = 1 ]
}

@test "the gt alias and a quoted > are the same filter" {
  linux_only || return 0
  start_demo 5 100
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'a=$(ss -H -t -l -n sport gt :1023); b=$(ss -H -t -l -n "sport > :1023"); [ -n "$a" ] && [ "$a" = "$b" ] && case $a in *":$1 "*) echo same ;; esac' lab "$PORT"
  [ "$output" = same ]
}

@test "an unquoted > in a filter is a shell redirect: the file :1 is created and ss never sees the expression" {
  linux_only || return 0
  mkdir "$BATS_TEST_TMPDIR/redir"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'cd "$1" && { ss -H -t -l -n sport > :1; } 2>/dev/null; ls' lab "$BATS_TEST_TMPDIR/redir"
  [ "$output" = ":1" ]
}

@test "ss -p names the owning process and pid for a socket of the same user" {
  linux_only || return 0
  start_demo 5 100
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'ss -H -t -l -n -p "sport = :$1"' lab "$PORT"
  [ "$status" -eq 0 ]
  [[ $output == *'users:(("sockdemo",pid='"$DEMO_PID"',fd='* ]]
}

@test "ss exits 0 when nothing matches, so port-open.sh must test the output" {
  linux_only || return 0
  start_demo 5 100
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'ss -H -t -l -n "sport = :$1"' lab "$CLOSED_PORT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run_lab "$LAB_DIR/port-open.sh" "$CLOSED_PORT"
  [ "$status" -eq 1 ]
  run_lab "$LAB_DIR/port-open.sh" "$PORT"
  [ "$status" -eq 0 ]
}

@test "an unknown state name is fatal with status 255" {
  linux_only || return 0
  run_lab_c 'ss -H -t -n state bogus'
  [ "$status" -eq 255 ]
  [[ $output == *"wrong state name: bogus"* ]]
}

@test "proc-net-tcp.sh on the live /proc/net/tcp agrees with ss: accept queue 1, unread 100" {
  linux_only || return 0
  start_demo 5 100
  run_lab "$LAB_DIR/proc-net-tcp.sh"
  [ "$status" -eq 0 ]
  [[ $'\n'$output$'\n' == *$'\nLISTEN 127.0.0.1:'"$PORT"$' 0.0.0.0:0 rx=1 tx=0\n'* ]]
  [[ $'\n'$output$'\n' == *$'\nESTAB 127.0.0.1:'"$PORT"' 127.0.0.1:'*' rx=100 tx=0'$'\n'* ]]
}

# --- ip: addresses, routes, syntax, output modes (Linux with iproute2) ---

@test "ip is iproute2 and not the BusyBox applet" {
  linux_only || return 0
  run_lab_c 'ip -V'
  [ "$status" -eq 0 ]
  [[ $output == *iproute2* ]]
}

@test "lo-addr.sh reads the loopback address with ip -o" {
  linux_only || return 0
  run_lab "$LAB_DIR/lo-addr.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "127.0.0.1/8" ]
}

@test "route-dev.sh asks the kernel with ip route get and finds lo for 127.0.0.1" {
  linux_only || return 0
  run_lab "$LAB_DIR/route-dev.sh" 127.0.0.1
  [ "$status" -eq 0 ]
  [ "$output" = "lo" ]
}

@test "object and command words are prefix-matched: ip -o a s equals ip -o address show" {
  linux_only || return 0
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'a=$(ip -o a s dev lo); b=$(ip -o address show dev lo); [ -n "$a" ] && [ "$a" = "$b" ] && echo same'
  [ "$output" = same ]
}

@test "ip m is maddress because the object table is scanned in order, not monitor" {
  linux_only || return 0
  run_lab_c 'ip m help 2>&1'
  [[ $output == *"Usage: ip maddr"* ]]
}

@test "ip -o keeps a record on one line and joins its continuation with a backslash" {
  linux_only || return 0
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'o=$(ip -o -4 address show dev lo | awk "/^ /{ n++ } END { print n + 0 }"); m=$(ip -4 address show dev lo | awk "/^ /{ n++ } END { print n + 0 }"); b=$(ip -o -4 address show dev lo); case $b in *\\*) bs=yes ;; *) bs=no ;; esac; echo "oneline-continuations=$o multiline-continuations-positive=$([ "$m" -ge 1 ] && echo yes || echo no) backslash=$bs"'
  [ "$output" = "oneline-continuations=0 multiline-continuations-positive=yes backslash=yes" ]
}

@test "ip -br prints name, state and address columns" {
  linux_only || return 0
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'ip -br -4 address show dev lo | awk "{ print \$1, \$3 }"'
  [ "$output" = "lo 127.0.0.1/8" ]
}

@test "ip -j prints compact JSON with the device name and the local address" {
  linux_only || return 0
  run_lab_c 'ip -j -4 address show dev lo'
  [ "$status" -eq 0 ]
  [[ $output == '[{'* ]]
  [[ $output == *'"ifname":"lo"'* ]]
  [[ $output == *'"local":"127.0.0.1"'* ]]
}

@test "an unknown object and a missing device both exit 1 with a message on stderr" {
  linux_only || return 0
  run_lab_c 'ip bogus 2>&1'
  [ "$status" -eq 1 ]
  [ "$output" = 'Object "bogus" is unknown, try "ip help".' ]
  run_lab_c 'ip address show dev nosuch0 2>&1'
  [ "$status" -eq 1 ]
  [ "$output" = 'Device "nosuch0" does not exist.' ]
}

@test "ip -batch stops at the first failure and -force keeps going but still exits non-zero" {
  linux_only || return 0
  printf '%s\n' 'bogus' 'route get 127.0.0.1' >"$BATS_TEST_TMPDIR/batch.ip"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'ip -batch "$1" 2>&1' lab "$BATS_TEST_TMPDIR/batch.ip"
  [ "$status" -ne 0 ]
  [[ $output != *"dev lo"* ]]
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'ip -force -batch "$1" 2>&1' lab "$BATS_TEST_TMPDIR/batch.ip"
  [ "$status" -ne 0 ]
  [[ $output == *"local 127.0.0.1 dev lo"* ]]
}

# --- shell quoting of filter words (no sockets, every host) ---

@test "an unquoted IPv6 literal in a filter is a glob: native zsh aborts, the other shells pass it through" {
  mkdir "$BATS_TEST_TMPDIR/empty"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'cd "$1" && printf "%s\n" dst [::1]:22' lab "$BATS_TEST_TMPDIR/empty"
  case $(lab_shell_family) in
    zsh)
      [ "$status" -ne 0 ]
      [[ $output == *"no matches found: [::1]:22"* ]]
      ;;
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      [ "$status" -eq 0 ]
      [ "$output" = "dst
[::1]:22" ]
      ;;
    *) false ;;
  esac
}

@test "the quoted IPv6 literal reaches the command unchanged in every shell" {
  mkdir "$BATS_TEST_TMPDIR/empty2"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'cd "$1" && printf "%s\n" "dst [::1]:22" "( sport = :22 or dport = :22 )"' lab "$BATS_TEST_TMPDIR/empty2"
  [ "$status" -eq 0 ]
  [ "$output" = "dst [::1]:22
( sport = :22 or dport = :22 )" ]
}
