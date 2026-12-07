#!/usr/bin/env bats
# Multiplexing against a real private sshd on 127.0.0.1 (see mux-lab.sh); needs an OpenSSH server binary.
# shellcheck disable=SC2016 # the single-quoted code belongs to the shell under test

setup() {
  load ../lib/lab
  LABDIR=$BATS_TEST_DIRNAME
  D=$BATS_TEST_TMPDIR
  STARTED=0
}

teardown() {
  if [ "$STARTED" = 1 ]; then
    run_lab "$LABDIR/mux-lab.sh" down "$D"
  fi
}

# start_lab [MAXSESSIONS]: start the private sshd.
start_lab() {
  run_lab "$LABDIR/mux-lab.sh" up "$D" "${1:-10}"
  STARTED=1
  [ "$status" -eq 0 ]
}

# sshm ARGS...: run ssh through the lab config (host alias "mux").
sshm() {
  run_lab "$LABDIR/sshm.sh" "$D" "$@"
  uncr
}

# uncr: ssh ends its own messages with CR LF; drop the CRs so assertions compare plain lines.
uncr() {
  output=${output//$'\r'/}
}

# accepted: how many TCP connections sshd has authenticated so far.
accepted() {
  grep -c 'Accepted publickey' "$D/sshd.log" || true
}

# master_pid: the pid the master reports for -O check.
master_pid() {
  local out
  out=$("$LABDIR/sshm.sh" "$D" -O check mux 2>&1) || true
  printf '%s\n' "$out" | sed -n 's/^Master running (pid=\([0-9]*\)).*/\1/p'
}

# assert_accepted N: sshd has authenticated exactly N connections.
assert_accepted() {
  local n
  n=$(accepted)
  [ "$n" = "$1" ]
}

# bg NAME REMOTE_COMMAND [SSH_ARGS...]: run a client in the background, output in NAME.out, status in NAME.rc.
# The launching shell runs without `run`, with every descriptor on /dev/null: `run` reads its output
# through a pipe, and the background subshell of mksh and yash keeps a saved copy of the shell's
# stdout (yash for the redirected subshell, Debian's mksh even after an `exec >file`), so a `run`
# around it would wait for the whole background job.
bg() {
  local name=$1 cmd=$2
  shift 2
  lab_shell_words
  "${LAB_SHELL_WORDS[@]}" -c 'l=$1; d=$2; shift 2; ( "$l/sshm.sh" "$d" "$@"; echo $? >"$d/$0.rc" ) >"$d/$0.out" 2>&1 </dev/null &' \
    "$name" "$LABDIR" "$D" "$@" mux "$cmd" >/dev/null 2>&1 </dev/null 3>&-
}

file_nonempty() { [ -s "$1" ]; }
port_closed() { ! bash -c '(exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null' _ "$1"; }
gone() { ! kill -0 "$1" 2>/dev/null; }

@test "three sessions through one master cost one sshd connection; direct ones cost one each" {
  start_lab
  sshm -fN -M mux
  [ "$status" -eq 0 ]
  assert_accepted 1
  for i in 1 2 3; do
    sshm mux "echo s$i"
    [ "$status" -eq 0 ]
    [ "$output" = "s$i" ]
  done
  assert_accepted 1
  for i in 1 2 3; do
    sshm -o ControlPath=none mux "echo d$i"
    [ "$status" -eq 0 ]
  done
  assert_accepted 4
}

@test "multiplexed sessions share the remote parent process; direct ones do not" {
  start_lab
  sshm -fN -M mux
  sshm mux 'echo $PPID'
  a=$output
  sshm mux 'echo $PPID'
  b=$output
  sshm -o ControlPath=none mux 'echo $PPID'
  c=$output
  [ -n "$a" ] && [ "$a" = "$b" ]
  [ "$c" != "$a" ]
}

@test "stdout, stderr and the exit status cross the control socket" {
  start_lab
  sshm -fN -M mux
  run_lab_c '"$1/sshm.sh" "$2" mux "echo out; echo err >&2; exit 7" 2>"$2/err"; echo "rc=$?"' _ "$LABDIR" "$D"
  [ "$output" = "out
rc=7" ]
  err=$(<"$D/err")
  [ "$err" = err ]
}

@test "a client -l is ignored by the master and runs as the master's user when ControlPath lacks %r" {
  start_lab
  me=$(id -un)
  sshm -fN -M mux
  sshm -l no-such-user-xyz mux 'id -un'
  [ "$status" -eq 0 ]
  [ "$output" = "$me" ]
  sshm -o ControlPath=none -l no-such-user-xyz mux 'id -un'
  [ "$status" -eq 255 ]
}

@test "ControlPersist=yes: the master outlives its first client; -O exit stops it and removes the socket" {
  start_lab
  sshm -o ControlMaster=auto -o ControlPersist=yes mux 'echo first'
  [ "$output" = first ]
  pid=$(master_pid)
  [ -n "$pid" ]
  kill -0 "$pid"
  [ -S "$D/cm" ]
  sshm -O check mux
  [ "$output" = "Master running (pid=$pid)" ]
  sshm -O exit mux
  [ "$output" = "Exit request sent." ]
  lab_poll 10 gone "$pid"
  [ ! -e "$D/cm" ]
}

@test "ControlPersist=5: the idle master exits by itself" {
  start_lab
  sshm -o ControlMaster=auto -o ControlPersist=5 mux true
  pid=$(master_pid)
  [ -n "$pid" ]
  kill -0 "$pid"
  lab_poll 20 gone "$pid"
  [ ! -e "$D/cm" ]
}

@test "-O stop removes the socket at once; a ControlPersist master then exits when its last session ends" {
  start_lab
  sshm -o ControlMaster=auto -o ControlPersist=yes mux true
  pid=$(master_pid)
  bg c1 'echo up; /bin/sleep 4'
  lab_poll 10 file_nonempty "$D/c1.out"
  sshm -O stop mux
  [ "$output" = "Stop listening request sent." ]
  [ ! -e "$D/cm" ]
  kill -0 "$pid"
  before=$(accepted)
  sshm mux 'echo direct'
  [ "$output" = direct ]
  assert_accepted "$((before + 1))"
  lab_poll 15 file_nonempty "$D/c1.rc"
  [ "$(<"$D/c1.rc")" = 0 ]
  lab_poll 10 gone "$pid"
}

@test "-O stop on an idle ControlPersist master makes it exit immediately" {
  start_lab
  sshm -o ControlMaster=auto -o ControlPersist=yes mux true
  pid=$(master_pid)
  kill -0 "$pid"
  sshm -O stop mux
  lab_poll 10 gone "$pid"
}

@test "after SIGKILL the socket file stays: a plain client complains and goes direct, an auto client replaces it" {
  start_lab
  sshm -o ControlMaster=auto -o ControlPersist=yes mux true
  pid=$(master_pid)
  kill -9 "$pid"
  lab_poll 10 gone "$pid"
  [ -S "$D/cm" ]
  run_lab_c '"$1/sshm.sh" "$2" mux "echo plain" 2>&1' _ "$LABDIR" "$D"
  uncr
  [ "$status" -eq 0 ]
  [ "$output" = "Control socket connect($D/cm): Connection refused
plain" ]
  [ -S "$D/cm" ]
  sshm -o ControlMaster=auto -o ControlPersist=yes mux 'echo auto'
  [ "$output" = auto ]
  new=$(master_pid)
  [ -n "$new" ] && [ "$new" != "$pid" ]
}

@test "a session refused by sshd MaxSessions falls back silently to a new connection" {
  start_lab 2
  sshm -fN -M mux
  bg c1 'echo up; /bin/sleep 8'
  bg c2 'echo up; /bin/sleep 8'
  lab_poll 10 file_nonempty "$D/c1.out"
  lab_poll 10 file_nonempty "$D/c2.out"
  assert_accepted 1
  sshm mux 'echo third'
  [ "$status" -eq 0 ]
  [[ $output == *'Session open refused by peer'* ]]
  [[ $output == *third ]]
  assert_accepted 2
}

@test "-O exit kills the sessions running through the master: the client gets 255" {
  start_lab
  sshm -fN -M mux
  bg c1 'echo up; /bin/sleep 8'
  lab_poll 10 file_nonempty "$D/c1.out"
  sshm -O exit mux
  lab_poll 10 file_nonempty "$D/c1.rc"
  [ "$(<"$D/c1.rc")" = 255 ]
}

@test "the master's own client stays alive until the passenger sessions end" {
  start_lab
  bg m 'echo $PPID; /bin/sleep 2' -M
  lab_poll 10 test -S "$D/cm"
  bg p 'echo $PPID; /bin/sleep 6'
  lab_poll 10 file_nonempty "$D/p.out"
  # The master's command is done after about two seconds, yet its client still runs.
  lab_poll 10 grep -q . "$D/m.out"
  /bin/sleep 3
  [ ! -e "$D/m.rc" ]
  lab_poll 15 file_nonempty "$D/p.rc"
  lab_poll 10 file_nonempty "$D/m.rc"
  [ "$(<"$D/p.rc")" = 0 ]
  [ "$(<"$D/m.rc")" = 0 ]
  read -r mppid <"$D/m.out"
  read -r pppid <"$D/p.out"
  [ "$mppid" = "$pppid" ]
}

@test "-O forward -R 0 reports the port sshd allocated; -O cancel closes it" {
  start_lab
  sshm -fN -M mux
  sshm -O forward -R 0:127.0.0.1:1 mux
  [ "$status" -eq 0 ]
  port=$output
  [[ $port =~ ^[0-9]+$ ]]
  [ "$port" -gt 0 ]
  # The probe runs under bash, which provides /dev/tcp, whatever LAB_SHELL is.
  run bash -c '(exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null' _ "$port"
  [ "$status" -eq 0 ]
  # The master matches a cancel against the forward as requested (listen port 0), not the allocated port.
  sshm -O cancel -R "$port:127.0.0.1:1" mux
  [[ $output == *"port not forwarded"* ]]
  run bash -c '(exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null' _ "$port"
  [ "$status" -eq 0 ]
  sshm -O cancel -R 0:127.0.0.1:1 mux
  [ "$status" -eq 0 ]
  lab_poll 10 port_closed "$port"
}

@test "the control socket is mode 0600 and no temporary link is left behind" {
  start_lab
  sshm -fN -M mux
  run_lab_c 'ls -l "$1/cm" | cut -c1-10' _ "$D"
  [ "$output" = "srw-------" ]
  run_lab_c 'ls "$1" | grep -c "^cm\."' _ "$D"
  [ "$output" = 0 ]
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

# mux_client: compile the protocol probe once per test.
mux_client() {
  "${CC:-cc}" -Wall -Wextra -Werror -o "$D/muxclient" "$LABDIR/muxclient.c"
}

@test "a hand-written client speaks protocol version 4 to the real master" {
  start_lab
  mux_client
  sshm -fN -M mux
  run "$D/muxclient" "$D/cm" hello
  [ "$status" -eq 0 ]
  # OpenSSH 10.3 added the "info" extension to the master's hello; earlier masters send none
  if ssh_at_least 10 3; then
    [ "$output" = "hello version=4 extension=info" ]
  else
    [ "$output" = "hello version=4 extension=none" ]
  fi
}

@test "MUX_C_ALIVE_CHECK returns the pid that ssh -O check prints" {
  start_lab
  mux_client
  sshm -fN -M mux
  pid=$(master_pid)
  [ -n "$pid" ]
  run "$D/muxclient" "$D/cm" alive
  [ "$status" -eq 0 ]
  [ "$output" = "alive reply=0x80000005 rid=77 pid=$pid" ]
}

@test "the master hangs up on a client that speaks another protocol version" {
  start_lab
  mux_client
  sshm -fN -M mux
  run "$D/muxclient" "$D/cm" badver
  [ "$status" -eq 0 ]
  [ "$output" = "badver eof=1" ]
  # The master itself is fine.
  sshm -O check mux
  [ "$status" -eq 0 ]
}

# path_of_length N: print a socket path of exactly N characters inside $D.
path_of_length() {
  local pad=$(($1 - ${#D} - 1))
  [ "$pad" -ge 1 ]
  printf '%s/' "$D"
  awk -v p="$pad" 'BEGIN { for (i = 0; i < p; i++) printf "c"; printf "\n" }'
}

@test "a master needs a ControlPath 17 bytes shorter than sun_path: it authenticates, then dies with 255" {
  start_lab
  "${CC:-cc}" -Wall -Wextra -Werror -o "$D/sunpath" "$LABDIR/sunpath.c"
  size=$("$D/sunpath")
  # The master binds "<ControlPath>.<16 random characters>" first, so the usable maximum is size - 18.
  fits=$(path_of_length "$((size - 18))")
  sshm -o "ControlPath=$fits" -o ControlMaster=auto -o ControlPersist=yes mux 'echo fits'
  [ "$status" -eq 0 ]
  [ "$output" = fits ]
  sshm -o "ControlPath=$fits" -O exit mux
  before=$(accepted)
  toolong=$(path_of_length "$((size - 17))")
  sshm -o "ControlPath=$toolong" -o ControlMaster=auto -o ControlPersist=yes mux 'echo never'
  [ "$status" -eq 255 ]
  [[ $output == *'too long for Unix domain socket'* ]]
  [[ $output != *never* ]]
  assert_accepted "$((before + 1))"
}

@test "ControlMaster yes never reuses an existing socket: after a crash it runs without sharing and says so" {
  start_lab
  sshm -o ControlMaster=auto -o ControlPersist=yes mux true
  pid=$(master_pid)
  kill -9 "$pid"
  lab_poll 10 gone "$pid"
  [ -S "$D/cm" ]
  sshm -fN -M mux
  [ "$status" -eq 0 ]
  [[ $output == "ControlSocket $D/cm already exists, disabling multiplexing" ]]
  run_lab_c '"$1/sshm.sh" "$2" -O check mux 2>&1' _ "$LABDIR" "$D"
  [ "$status" -eq 255 ]
  [[ $output == *'Connection refused'* ]]
}
