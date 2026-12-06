#!/usr/bin/env bats
# Tests for SysV init scripts, runlevel directories, LSB dependency headers, the systemd
# SysV generator model, init respawn throttling, and orphan adoption.

# shellcheck disable=SC2030,SC2031 # every @test runs in its own subshell, so exports do not leak between tests

setup() {
  load ../lib/lab
  INITSCRIPT="$BATS_TEST_DIRNAME/initscript.sh"
  NAIVE="$BATS_TEST_DIRNAME/naive-initscript.sh"
  RC="$BATS_TEST_DIRNAME/rc.sh"
  LSB_ORDER="$BATS_TEST_DIRNAME/lsb-order.sh"
  TO_UNIT="$BATS_TEST_DIRNAME/sysv-to-unit.sh"
  RESPAWN="$BATS_TEST_DIRNAME/respawn-throttle.sh"
  SUPERVISE="$BATS_TEST_DIRNAME/supervise.sh"
  PROBE_SRC="$BATS_TEST_DIRNAME/reaper_probe.c"
  PROBE="$BATS_TEST_TMPDIR/reaper_probe"
  export SVC_RUNDIR="$BATS_TEST_TMPDIR/run"
  export LC_ALL=C
  unset SVC_NAME SVC_BIN SVC_SECS SVC_COMM SVC_STOP_TIMEOUT SVC_LEAK SVC_DEFAULTS
  mkdir -p "$SVC_RUNDIR"
  : >"$BATS_TEST_TMPDIR/extra.pids"
}

teardown() {
  # Kill every process the test started, but only when it still has the name we gave it.
  local f pid
  for f in "$SVC_RUNDIR"/*.pid "$BATS_TEST_TMPDIR/extra.pids"; do
    [ -r "$f" ] || continue
    while read -r pid; do
      case $pid in "" | *[!0-9]*) continue ;; *) ;; esac
      case $(proc_comm "$pid") in
        sleep | tail | sh) kill -KILL "$pid" 2>/dev/null || true ;;
        *) ;;
      esac
    done <"$f"
  done
}

# proc_comm PID: print the name PID runs under (procfs on Linux, ps elsewhere), without a directory.
proc_comm() {
  local c
  if [ -r "/proc/$1/comm" ]; then
    read -r c <"/proc/$1/comm" || true
  else
    c=$(ps -o comm= -p "$1" 2>/dev/null) || true
  fi
  printf '%s\n' "${c##*/}"
}

# pid_state PID: print the one-letter state of PID, or nothing when it does not exist.
pid_state() {
  local st
  if [ -r "/proc/$1/status" ]; then
    awk '$1 == "State:" { print $2 }' "/proc/$1/status" 2>/dev/null
  else
    st=$(ps -o stat= -p "$1" 2>/dev/null) || true
    st=${st# }
    printf '%s\n' "${st%"${st#?}"}"
  fi
}

# pid_gone PID: true once PID has exited (a zombie counts as exited).
pid_gone() {
  case $(pid_state "$1") in "" | Z) return 0 ;; *) return 1 ;; esac
}

pid_alive() { ! pid_gone "$1"; }
comm_is() {
  local c
  c=$(proc_comm "$1")
  [ "$c" = "$2" ]
}
file_nonempty() { [ -s "$1" ]; }

# wait_running: wait until the init script reports the service running (exec has happened).
wait_running() {
  lab_shell_words
  lab_poll 10 "${LAB_SHELL_WORDS[@]}" "$INITSCRIPT" status >/dev/null
}

# spawn_bystander: start an unrelated long-lived process, record its PID, print it.
spawn_bystander() {
  tail -f /dev/null </dev/null >/dev/null 2>&1 3>&- &
  local pid=$!
  echo "$pid" >>"$BATS_TEST_TMPDIR/extra.pids"
  lab_poll 5 comm_is "$pid" tail
  printf '%s\n' "$pid"
}

# --- the init script contract ------------------------------------------------

@test "start launches the daemon, writes the pid file, and status reports 0" {
  run_lab "$INITSCRIPT" start
  [ "$status" -eq 0 ]
  pid=$(cat "$SVC_RUNDIR/labsvc.pid")
  [ "$output" = "Starting labsvc: pid $pid" ]
  wait_running
  run_lab "$INITSCRIPT" status
  [ "$status" -eq 0 ]
  [ "$output" = "labsvc is running (pid $pid)" ]
  comm=$(proc_comm "$pid")
  [ "$comm" = sleep ]
}

@test "start twice leaves exactly one daemon" {
  run_lab "$INITSCRIPT" start
  [ "$status" -eq 0 ]
  first=$(cat "$SVC_RUNDIR/labsvc.pid")
  wait_running
  run_lab "$INITSCRIPT" start
  [ "$status" -eq 0 ]
  [ "$output" = "labsvc already running (pid $first)" ]
  now=$(cat "$SVC_RUNDIR/labsvc.pid")
  [ "$now" = "$first" ]
}

@test "stop ends the daemon, removes the pid file, and a second stop still succeeds" {
  run_lab "$INITSCRIPT" start
  pid=$(cat "$SVC_RUNDIR/labsvc.pid")
  wait_running
  run_lab "$INITSCRIPT" stop
  [ "$status" -eq 0 ]
  [ "$output" = "Stopped labsvc" ]
  pid_gone "$pid"
  [ ! -e "$SVC_RUNDIR/labsvc.pid" ]
  run_lab "$INITSCRIPT" stop
  [ "$status" -eq 0 ]
  [ "$output" = "labsvc is not running" ]
}

@test "status returns the LSB codes 3 (stopped), 0 (running), 1 (dead with pid file), 4 (malformed pid file)" {
  run_lab "$INITSCRIPT" status
  [ "$status" -eq 3 ]
  run_lab "$INITSCRIPT" start
  wait_running
  run_lab "$INITSCRIPT" status
  [ "$status" -eq 0 ]
  pid=$(cat "$SVC_RUNDIR/labsvc.pid")
  kill -KILL "$pid"
  lab_poll 5 pid_gone "$pid"
  run_lab "$INITSCRIPT" status
  [ "$status" -eq 1 ]
  [ "$output" = "labsvc is dead but its pid file exists" ]
  printf 'not-a-pid\n' >"$SVC_RUNDIR/labsvc.pid"
  run_lab "$INITSCRIPT" status
  [ "$status" -eq 4 ]
  printf '0\n' >"$SVC_RUNDIR/labsvc.pid"
  run_lab "$INITSCRIPT" status
  [ "$status" -eq 4 ]
}

@test "a stale pid file naming an unrelated live process is dead, and stop leaves that process alone" {
  bystander=$(spawn_bystander)
  printf '%s\n' "$bystander" >"$SVC_RUNDIR/labsvc.pid"
  # a bare kill -0 would call this running; the name check does not
  kill -0 "$bystander"
  run_lab "$INITSCRIPT" status
  [ "$status" -eq 1 ]
  run_lab "$INITSCRIPT" stop
  [ "$status" -eq 0 ]
  [ ! -e "$SVC_RUNDIR/labsvc.pid" ]
  pid_alive "$bystander"
  comm=$(proc_comm "$bystander")
  [ "$comm" = tail ]
}

@test "stop escalates to SIGKILL when the daemon ignores SIGTERM" {
  # exec keeps an ignored disposition, so the sleep that replaces the shell still ignores SIGTERM
  cat >"$BATS_TEST_TMPDIR/defaults" <<'DEFAULTS'
svc_run() {
  exec /bin/sh -c 'trap "" TERM; exec /bin/sleep 300'
}
DEFAULTS
  export SVC_DEFAULTS="$BATS_TEST_TMPDIR/defaults"
  export SVC_STOP_TIMEOUT=1
  run_lab "$INITSCRIPT" start
  [ "$status" -eq 0 ]
  pid=$(cat "$SVC_RUNDIR/labsvc.pid")
  wait_running
  run_lab "$INITSCRIPT" stop
  [ "$status" -eq 0 ]
  case $output in
    *"labsvc did not stop after 1s, sending SIGKILL"*) ;;
    *) false ;;
  esac
  pid_gone "$pid"
}

@test "start returns 0 even when the daemon dies at once, and status then reports 1" {
  # false lives in /usr/bin on macOS and in /bin or /usr/bin on Linux
  for SVC_BIN in /usr/bin/false /bin/false; do
    [ -x "$SVC_BIN" ] && break
  done
  [ -x "$SVC_BIN" ]
  export SVC_BIN
  run_lab "$INITSCRIPT" start
  [ "$status" -eq 0 ]
  lab_poll 10 file_nonempty "$SVC_RUNDIR/labsvc.pid"
  dead=$(cat "$SVC_RUNDIR/labsvc.pid")
  lab_poll 10 pid_gone "$dead"
  run_lab "$INITSCRIPT" status
  [ "$status" -eq 1 ]
}

@test "exit codes 5 (not installed), 6 (not configured), 3 (reload), 2 (bad argument)" {
  SVC_BIN=/nonexistent/daemon run_lab "$INITSCRIPT" start
  [ "$status" -eq 5 ]
  (
    unset SVC_RUNDIR
    run_lab "$INITSCRIPT" start
    [ "$status" -eq 6 ]
  )
  run_lab "$INITSCRIPT" reload
  [ "$status" -eq 3 ]
  run_lab "$INITSCRIPT" frobnicate
  [ "$status" -eq 2 ]
  case $output in
    "Usage: "*"{start|stop|restart|try-restart|force-reload|status}") ;;
    *) false ;;
  esac
}

@test "force-reload restarts with a new pid and try-restart does nothing for a stopped service" {
  run_lab "$INITSCRIPT" try-restart
  [ "$status" -eq 0 ]
  [ ! -e "$SVC_RUNDIR/labsvc.pid" ]
  run_lab "$INITSCRIPT" start
  first=$(cat "$SVC_RUNDIR/labsvc.pid")
  wait_running
  run_lab "$INITSCRIPT" force-reload
  [ "$status" -eq 0 ]
  second=$(cat "$SVC_RUNDIR/labsvc.pid")
  [ "$first" != "$second" ]
  pid_gone "$first"
  wait_running
  comm=$(proc_comm "$second")
  [ "$comm" = sleep ]
}

@test "a daemon that keeps the caller's stdout makes command substitution wait until it exits" {
  lab_shell_words
  export SVC_LEAK=1 SVC_SECS=3
  out=$("${LAB_SHELL_WORDS[@]}" "$INITSCRIPT" start)
  pid=$(cat "$SVC_RUNDIR/labsvc.pid")
  [ "$out" = "Starting labsvc: pid $pid" ]
  # Linux closes the daemon's stdout just before /proc publishes its zombie state.
  # A one-second poll covers that transition, but cannot cover the three-second sleep.
  lab_poll 1 pid_gone "$pid"
}

@test "a daemon with its descriptors redirected lets command substitution return while it runs" {
  lab_shell_words
  export SVC_SECS=300
  out=$("${LAB_SHELL_WORDS[@]}" "$INITSCRIPT" start)
  pid=$(cat "$SVC_RUNDIR/labsvc.pid")
  [ "$out" = "Starting labsvc: pid $pid" ]
  pid_alive "$pid"
}

@test "a naive set -e script fails stop when nothing is running, which LSB calls success" {
  run_lab "$NAIVE" stop
  [ "$status" -ne 0 ]
  run_lab "$INITSCRIPT" stop
  [ "$status" -eq 0 ]
}

@test "a naive script started twice orphans the first daemon, and stop reaches only the second" {
  run_lab "$NAIVE" start
  [ "$status" -eq 0 ]
  first=$(cat "$SVC_RUNDIR/naive.pid")
  echo "$first" >>"$BATS_TEST_TMPDIR/extra.pids"
  lab_poll 5 comm_is "$first" sleep
  run_lab "$NAIVE" start
  [ "$status" -eq 0 ]
  second=$(cat "$SVC_RUNDIR/naive.pid")
  [ "$first" != "$second" ]
  lab_poll 5 comm_is "$second" sleep
  run_lab "$NAIVE" stop
  [ "$status" -eq 0 ]
  lab_poll 5 pid_gone "$second"
  pid_alive "$first"
}

# --- runlevel directories ----------------------------------------------------

# log_is TEXT: true when the recording log holds exactly TEXT.
log_is() {
  local got
  got=$(cat "$RC_LOG")
  [ "$got" = "$1" ]
}

# mk_rc ROOT: build ROOT/init.d with recording scripts a, b, c, d and an empty rc2.d.
mk_rc() {
  local n
  mkdir -p "$1/init.d" "$1/rc2.d" "$1/rc6.d"
  for n in a b c d; do
    # shellcheck disable=SC2016 # the generated script expands these when it runs
    printf '#!/bin/sh\nprintf "%%s %%s\\n" "${0##*/}" "$1" >>"$RC_LOG"\n' >"$1/init.d/$n"
    chmod +x "$1/init.d/$n"
  done
  # shellcheck disable=SC2016 # the generated script expands these when it runs
  printf '#!/bin/sh\nprintf "%%s %%s\\n" "${0##*/}" "$1" >>"$RC_LOG"\nexit 3\n' >"$1/init.d/failing"
  chmod +x "$1/init.d/failing"
  export RC_LOG="$1/log"
  : >"$RC_LOG"
}

@test "rc runs the K links with stop, then the S links with start, each in name order" {
  mk_rc "$BATS_TEST_TMPDIR/etc"
  ln -s ../init.d/a "$BATS_TEST_TMPDIR/etc/rc2.d/S20a"
  ln -s ../init.d/b "$BATS_TEST_TMPDIR/etc/rc2.d/S10b"
  ln -s ../init.d/c "$BATS_TEST_TMPDIR/etc/rc2.d/K05c"
  ln -s ../init.d/d "$BATS_TEST_TMPDIR/etc/rc2.d/K01d"
  run_lab "$RC" "$BATS_TEST_TMPDIR/etc" 2 3
  [ "$status" -eq 0 ]
  log_is "K01d stop
K05c stop
S10b start
S20a start"
}

@test "rc skips every K link when there is no previous runlevel" {
  mk_rc "$BATS_TEST_TMPDIR/etc"
  ln -s ../init.d/a "$BATS_TEST_TMPDIR/etc/rc2.d/S20a"
  ln -s ../init.d/c "$BATS_TEST_TMPDIR/etc/rc2.d/K05c"
  run_lab "$RC" "$BATS_TEST_TMPDIR/etc" 2
  [ "$status" -eq 0 ]
  log_is "S20a start"
}

@test "rc passes stop to the S links of runlevels 0 and 6" {
  mk_rc "$BATS_TEST_TMPDIR/etc"
  ln -s ../init.d/a "$BATS_TEST_TMPDIR/etc/rc6.d/S20a"
  ln -s ../init.d/c "$BATS_TEST_TMPDIR/etc/rc6.d/K10c"
  run_lab "$RC" "$BATS_TEST_TMPDIR/etc" 6 2
  [ "$status" -eq 0 ]
  log_is "K10c stop
S20a stop"
}

@test "rc orders by name in the C locale: unpadded S10 runs before S9" {
  mk_rc "$BATS_TEST_TMPDIR/etc"
  ln -s ../init.d/a "$BATS_TEST_TMPDIR/etc/rc2.d/S10a"
  ln -s ../init.d/b "$BATS_TEST_TMPDIR/etc/rc2.d/S9b"
  run_lab "$RC" "$BATS_TEST_TMPDIR/etc" 2 N
  [ "$status" -eq 0 ]
  log_is "S10a start
S9b start"
}

@test "rc runs a link twice when an unpadded order number is a prefix of another" {
  # group S1 matches the glob S1*, which also matches S10b: the sequential branch of Debian's rc
  mk_rc "$BATS_TEST_TMPDIR/etc"
  ln -s ../init.d/a "$BATS_TEST_TMPDIR/etc/rc2.d/S1a"
  ln -s ../init.d/b "$BATS_TEST_TMPDIR/etc/rc2.d/S10b"
  run_lab "$RC" "$BATS_TEST_TMPDIR/etc" 2 N
  [ "$status" -eq 0 ]
  log_is "S10b start
S10b start
S1a start"
}

@test "rc keeps going after a failing script, ignores a dangling link, and exits 0" {
  mk_rc "$BATS_TEST_TMPDIR/etc"
  ln -s ../init.d/failing "$BATS_TEST_TMPDIR/etc/rc2.d/S10failing"
  ln -s ../init.d/missing "$BATS_TEST_TMPDIR/etc/rc2.d/S15missing"
  ln -s ../init.d/a "$BATS_TEST_TMPDIR/etc/rc2.d/S20a"
  run_lab "$RC" "$BATS_TEST_TMPDIR/etc" 2 N
  [ "$status" -eq 0 ]
  log_is "S10failing start
S20a start"
}

@test "rc does nothing for a runlevel without a directory" {
  mk_rc "$BATS_TEST_TMPDIR/etc"
  run_lab "$RC" "$BATS_TEST_TMPDIR/etc" 4 2
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$RC_LOG" ]
}

# --- LSB headers and ordering --------------------------------------------------

# mk_lsb DIR NAME PROVIDES REQ_START SHOULD_START REQ_STOP: write a script with an LSB block.
mk_lsb() {
  {
    printf '#!/bin/sh\n### BEGIN INIT INFO\n'
    if [ -n "$3" ]; then printf '# Provides:          %s\n' "$3"; fi
    if [ -n "$4" ]; then printf '# Required-Start:    %s\n' "$4"; fi
    if [ -n "$5" ]; then printf '# Should-Start:      %s\n' "$5"; fi
    if [ -n "${6-}" ]; then printf '# Required-Stop:     %s\n' "$6"; fi
    printf '# Short-Description: %s\n### END INIT INFO\n:\n' "$2"
  } >"$1/$2"
  chmod +x "$1/$2"
}

# each_awk: run the body once per awk implementation installed (the shell never changes the awk).
lsb_order_with_every_awk() {
  local cmd first="" got awks
  awks=$(lab_awks)
  while read -r cmd; do
    [ -n "$cmd" ] || continue
    got=$(AWK="$cmd" "${LAB_SHELL_WORDS[@]}" "$LSB_ORDER" "$@") || return 1
    if [ -z "$first" ]; then
      first=$got
    elif [ "$got" != "$first" ]; then
      echo "awk '$cmd' disagrees: $got" >&2
      return 1
    fi
  done <<EOF
$awks
EOF
  printf '%s\n' "$first"
}

@test "lsb-order puts providers first and treats an unprovided \$facility as present" {
  lab_shell_words
  d="$BATS_TEST_TMPDIR/initd"
  mkdir -p "$d"
  # shellcheck disable=SC2016 # a literal LSB facility name, not an expansion
  mk_lsb "$d" a a '$local_fs' ''
  mk_lsb "$d" b b a ''
  mk_lsb "$d" c c 'b a' ''
  # shellcheck disable=SC2016 # a literal LSB facility name, not an expansion
  mk_lsb "$d" d d '$network' ''
  mk_lsb "$d" e e '' c
  run lsb_order_with_every_awk "$d"
  [ "$status" -eq 0 ]
  [ "$output" = "0 a
0 d
1 b
2 c
3 e" ]
}

@test "lsb-order resolves a Provides alias and uses the file name when Provides is absent" {
  lab_shell_words
  d="$BATS_TEST_TMPDIR/initd"
  mkdir -p "$d"
  mk_lsb "$d" exim4 '' '' ''
  mk_lsb "$d" mta 'mail-transport-agent' '' ''
  mk_lsb "$d" app app 'mail-transport-agent' ''
  mk_lsb "$d" web web 'exim4' ''
  run lsb_order_with_every_awk "$d"
  [ "$status" -eq 0 ]
  [ "$output" = "0 exim4
0 mta
1 app
1 web" ]
}

@test "lsb-order --stop stops dependents before the services they need" {
  lab_shell_words
  d="$BATS_TEST_TMPDIR/initd"
  mkdir -p "$d"
  mk_lsb "$d" a a '' '' ''
  mk_lsb "$d" b b '' '' a
  mk_lsb "$d" c c '' '' b
  run lsb_order_with_every_awk --stop "$d"
  [ "$status" -eq 0 ]
  [ "$output" = "0 c
1 b
2 a" ]
}

@test "lsb-order rejects a cycle among Required-Start edges with status 2" {
  lab_shell_words
  d="$BATS_TEST_TMPDIR/initd"
  mkdir -p "$d"
  mk_lsb "$d" x x y ''
  mk_lsb "$d" y y x ''
  run "${LAB_SHELL_WORDS[@]}" "$LSB_ORDER" "$d"
  [ "$status" -eq 2 ]
  case $output in
    *"dependency cycle among Required edges"*) ;;
    *) false ;;
  esac
}

@test "lsb-order drops a Should-Start edge that would close a cycle" {
  lab_shell_words
  d="$BATS_TEST_TMPDIR/initd"
  mkdir -p "$d"
  mk_lsb "$d" p p q ''
  mk_lsb "$d" q q '' p
  run "${LAB_SHELL_WORDS[@]}" "$LSB_ORDER" "$d"
  [ "$status" -eq 0 ]
  case $output in
    *"dropped Should edges to break a cycle"*) ;;
    *) false ;;
  esac
  case $output in
    *"0 q"*"1 p"*) ;;
    *) false ;;
  esac
}

@test "lsb-order exits 3 for a Required-Start facility nothing provides" {
  lab_shell_words
  d="$BATS_TEST_TMPDIR/initd"
  mkdir -p "$d"
  mk_lsb "$d" m m 'ghost-service' ''
  run "${LAB_SHELL_WORDS[@]}" "$LSB_ORDER" "$d"
  [ "$status" -eq 3 ]
  case $output in
    *"m needs facility ghost-service that no script provides"*) ;;
    *) false ;;
  esac
}

# --- the systemd SysV generator model -------------------------------------------

mk_foo() {
  cat >"$1" <<'FOO'
#!/bin/sh
# chkconfig: 2345 20 80
# pidfile: /run/foo.pid
### BEGIN INIT INFO
# Provides:          foo foo-alias $time
# Required-Start:    $local_fs $network $remote_fs $syslog bar.sh
# Should-Start:      $named
# X-Start-Before:    baz
# Default-Start:     3
# Default-Stop:      0 1 6
# Short-Description: Foo daemon
# Description:       A longer
#   description
### END INIT INFO
case $1 in
  start | stop) ;;
  *) echo "Usage: $0 {start|stop|reload|status}" ;;
esac
FOO
}

@test "sysv-to-unit translates LSB facilities, the pid file, and the S links into a wrapper unit" {
  d="$BATS_TEST_TMPDIR/etc"
  mkdir -p "$d/init.d" "$d/rc2.d" "$d/rc3.d" "$d/rc5.d"
  mk_foo "$d/init.d/foo"
  chmod +x "$d/init.d/foo"
  ln -s ../init.d/foo "$d/rc2.d/S20foo"
  ln -s ../init.d/foo "$d/rc3.d/S20foo"
  ln -s ../init.d/foo "$d/rc5.d/S20foo"
  run_lab "$TO_UNIT" --rcd "$d" "$d/init.d/foo"
  [ "$status" -eq 0 ]
  [ "$output" = "# Automatically generated by systemd-sysv-generator (lab model)

[Unit]
Documentation=man:systemd-sysv-generator(8)
SourcePath=$d/init.d/foo
Description=LSB: Foo daemon
Before=time-sync.target
Before=baz.service
Before=multi-user.target
Before=graphical.target
After=network-online.target
After=remote-fs.target
After=bar.service
After=nss-lookup.target
Wants=time-sync.target
Wants=network-online.target

[Service]
Type=forking
Restart=no
TimeoutSec=5min
IgnoreSIGPIPE=no
KillMode=process
GuessMainPID=no
RemainAfterExit=no
PIDFile=/run/foo.pid
SuccessExitStatus=5 6
ExecStart=$d/init.d/foo start
ExecStop=$d/init.d/foo stop
ExecReload=$d/init.d/foo reload
WantedBy=multi-user.target
WantedBy=graphical.target" ]
}

@test "sysv-to-unit ignores Default-Start: only S links decide the wanting targets" {
  d="$BATS_TEST_TMPDIR/etc"
  mkdir -p "$d/init.d" "$d/rc5.d"
  mk_foo "$d/init.d/foo"
  ln -s ../init.d/foo "$d/rc5.d/S20foo"
  run_lab "$TO_UNIT" --rcd "$d" "$d/init.d/foo"
  [ "$status" -eq 0 ]
  case $output in
    *"WantedBy=graphical.target"*) ;;
    *) false ;;
  esac
  case $output in
    *"multi-user.target"*) false ;;
    *) ;;
  esac
  # without any S link the unit is generated but nothing wants it
  run_lab "$TO_UNIT" "$d/init.d/foo"
  [ "$status" -eq 0 ]
  case $output in
    *"WantedBy="*) false ;;
    *) ;;
  esac
}

@test "sysv-to-unit without a pid file keeps the unit active after the script exits" {
  d="$BATS_TEST_TMPDIR/etc"
  mkdir -p "$d/init.d"
  mk_foo "$d/init.d/foo"
  grep -v '^# pidfile:' "$d/init.d/foo" >"$d/init.d/foo.new"
  mv "$d/init.d/foo.new" "$d/init.d/foo"
  run_lab "$TO_UNIT" "$d/init.d/foo"
  [ "$status" -eq 0 ]
  case $output in
    *"RemainAfterExit=yes"*) ;;
    *) false ;;
  esac
  case $output in
    *"PIDFile="*) false ;;
    *) ;;
  esac
  # a relative pid file is rejected, so it behaves the same
  printf '#!/bin/sh\n# pidfile: run/foo.pid\n### BEGIN INIT INFO\n# Provides: foo\n### END INIT INFO\n' >"$d/init.d/rel"
  run_lab "$TO_UNIT" "$d/init.d/rel"
  [ "$status" -eq 0 ]
  case $output in
    *"RemainAfterExit=yes"*) ;;
    *) false ;;
  esac
  case $output in
    *"PIDFile="*) false ;;
    *) ;;
  esac
}

@test "sysv-to-unit gives a script without an LSB block a SYSV description and no SuccessExitStatus" {
  d="$BATS_TEST_TMPDIR/etc"
  mkdir -p "$d/init.d"
  # shellcheck disable=SC2016 # the generated script keeps its own $1
  printf '#!/bin/sh\n# chkconfig: 35 80 20\n# description: Old style daemon\ncase $1 in start) ;; esac\n' >"$d/init.d/old"
  run_lab "$TO_UNIT" "$d/init.d/old"
  [ "$status" -eq 0 ]
  case $output in
    *"Description=SYSV: Old style daemon"*) ;;
    *) false ;;
  esac
  case $output in
    *"SuccessExitStatus"*) false ;;
    *) ;;
  esac
  case $output in
    *"ExecReload"*) false ;;
    *) ;;
  esac
}

# --- respawn throttle -----------------------------------------------------------

@test "init disables an entry on the eleventh spawn within the 120 second test window" {
  events=$(awk 'BEGIN { for (i = 0; i < 12; i++) printf "s%d ", 1000 + i }')
  # shellcheck disable=SC2086,SC2248 # one event per word
  run_lab "$RESPAWN" $events
  [ "$status" -eq 0 ]
  [ "$output" = "s1000 spawn
s1001 spawn
s1002 spawn
s1003 spawn
s1004 spawn
s1005 spawn
s1006 spawn
s1007 spawn
s1008 spawn
s1009 spawn
s1010 disabled
s1011 disabled" ]
}

@test "the respawn window is anchored at the first spawn: 11 second spacing trips it, 12 does not" {
  fast=$(awk 'BEGIN { for (i = 0; i < 11; i++) printf "s%d ", 1000 + 11 * i }')
  # shellcheck disable=SC2086,SC2248 # one event per word
  run_lab "$RESPAWN" $fast
  [ "$status" -eq 0 ]
  last=$(printf '%s\n' "$output" | tail -n 1)
  [ "$last" = "s1110 disabled" ]
  slow=$(awk 'BEGIN { for (i = 0; i < 11; i++) printf "s%d ", 1000 + 12 * i }')
  # shellcheck disable=SC2086,SC2248 # one event per word
  run_lab "$RESPAWN" $slow
  [ "$status" -eq 0 ]
  last=$(printf '%s\n' "$output" | tail -n 1)
  [ "$last" = "s1120 spawn" ]
}

@test "a disabled entry is retried only after more than 300 seconds" {
  events=$(awk 'BEGIN { for (i = 0; i < 11; i++) printf "s%d ", 1000 + i }')
  # disabled at s1010: tm = 1010, so fail_check frees it when 1010 + 300 < t
  # shellcheck disable=SC2086,SC2248 # one event per word
  run_lab "$RESPAWN" $events c1309 c1310 c1311 s1312
  [ "$status" -eq 0 ]
  tail4=$(printf '%s\n' "$output" | tail -n 4)
  [ "$tail4" = "c1309 waiting
c1310 waiting
c1311 enabled
s1312 spawn" ]
}

# --- supervision from a shell and orphan adoption -----------------------------------

@test "wait reports a SIGTERM death as 143, 271 in ksh93 and 399 in yash" {
  lab_shell_words
  pf="$BATS_TEST_TMPDIR/child.pid"
  "${LAB_SHELL_WORDS[@]}" "$SUPERVISE" "$pf" /bin/sleep 30 >"$BATS_TEST_TMPDIR/out" 2>"$BATS_TEST_TMPDIR/err" 3>&- &
  sup=$!
  echo "$sup" >>"$BATS_TEST_TMPDIR/extra.pids"
  lab_poll 10 file_nonempty "$pf"
  child=$(cat "$pf")
  echo "$child" >>"$BATS_TEST_TMPDIR/extra.pids"
  # kill only after exec: a shell that has not exec'd yet may catch or defer the signal
  lab_poll 10 comm_is "$child" sleep
  kill -TERM "$child"
  wait "$sup"
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | mksh | posh) expected=143 ;;
    ksh93) expected=271 ;;
    yash) expected=399 ;;
    *) false ;;
  esac
  got=$(cat "$BATS_TEST_TMPDIR/out")
  [ "$got" = "status=$expected" ]
}

@test "native zsh does not split an unquoted expansion, which is why the lab scripts emulate sh" {
  # shellcheck disable=SC2016 # expansions belong to the shell under test
  run_lab_c 'v="a b"; set -- $v; echo $#'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "$output" = 1 ] ;;
    bash | zsh-sh | dash | busybox | mksh | posh | ksh93 | yash) [ "$output" = 2 ] ;;
    *) false ;;
  esac
}

build_probe() {
  "${CC:-cc}" -O2 -Wall -Wextra -pedantic -Werror "$PROBE_SRC" -o "$PROBE"
}

@test "the probe reports subreaper support exactly where the platform has it" {
  build_probe
  supported=$("$PROBE" supported)
  os=$(uname -s)
  case $supported in
    1) [ "$os" = Linux ] ;;
    0) [ "$os" != Linux ] ;;
    *) false ;;
  esac
}

@test "without a subreaper the orphan goes to init, not to the process that forked it" {
  build_probe
  supported=$("$PROBE" supported)
  # shellcheck disable=SC2016 # expansions belong to the shell under test
  run_lab_c '"$1" plain' -- "$PROBE"
  [ "$status" -eq 0 ]
  case $supported in
    1) [ "$output" = "reparented-to-self=0 reaped=0" ] ;;
    0) [ "$output" = "unsupported" ] ;;
    *) false ;;
  esac
}

@test "a subreaper adopts the orphan and collects its exit status, as a container init does" {
  build_probe
  supported=$("$PROBE" supported)
  # shellcheck disable=SC2016 # expansions belong to the shell under test
  run_lab_c '"$1" subreaper' -- "$PROBE"
  [ "$status" -eq 0 ]
  case $supported in
    1) [ "$output" = "reparented-to-self=1 reaped=1 status=7" ] ;;
    0) [ "$output" = "unsupported" ] ;;
    *) false ;;
  esac
}
