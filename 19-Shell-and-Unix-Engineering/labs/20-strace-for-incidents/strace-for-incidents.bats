#!/usr/bin/env bats
# Tests for strace-preflight.sh and strace-triage.sh, plus the shell facts the note's Portability
# table states. No test needs ptrace: the preflight reads a fabricated /proc tree and the triage reads
# a hand-written log in strace's documented text format (fixtures/incident.strace is NOT captured
# output). One test runs the real strace when this machine has one.

# shellcheck disable=SC2016 # the single-quoted code strings belong to the shell under test

setup() {
  load ../lib/lab
  PRE="$BATS_TEST_DIRNAME/strace-preflight.sh"
  TRI="$BATS_TEST_DIRNAME/strace-triage.sh"
  FIX="$BATS_TEST_DIRNAME/fixtures/incident.strace"
  FAKE="$BATS_TEST_TMPDIR/proc"
  mkdir -p "$FAKE/self" "$FAKE/sys/kernel/yama"
  printf '#!/bin/sh\nexit 0\n' >"$BATS_TEST_TMPDIR/strace"
  chmod +x "$BATS_TEST_TMPDIR/strace"
  export PROC_ROOT="$FAKE"
  export STRACE_BIN="$BATS_TEST_TMPDIR/strace"
  ME=$(id -u)
}

# fake_self CAPEFF: the caller's effective capability mask as /proc/self/status shows it.
fake_self() {
  printf 'Name:\tbats\nCapEff:\t%s\n' "$1" >"$FAKE/self/status"
}

# fake_yama SCOPE: the Yama ptrace_scope value.
fake_yama() {
  printf '%s\n' "$1" >"$FAKE/sys/kernel/yama/ptrace_scope"
}

# fake_pid PID STATE TRACERPID UID: a target process.
fake_pid() {
  mkdir -p "$FAKE/$1"
  printf 'Name:\tvictim\nState:\t%s\nTracerPid:\t%s\nUid:\t%s\t%s\t%s\t%s\n' "$2" "$3" "$4" "$4" "$4" "$4" >"$FAKE/$1/status"
}

NOCAP=0000000000000000
ROOTCAP=000001ffffffffff

@test "preflight: a missing strace exits 127 with verdict=no-strace" {
  export STRACE_BIN="$BATS_TEST_TMPDIR/no-such-strace"
  fake_self "$ROOTCAP"
  run_lab "$PRE" 900
  [ "$status" -eq 127 ]
  case $output in
    *verdict=no-strace*) ;;
    *) false ;;
  esac
  case $output in
    *verdict=ok*) false ;;
    *) ;;
  esac
}

@test "preflight: an existing tracer blocks the attach even for root" {
  fake_self "$ROOTCAP"
  fake_yama 0
  fake_pid 900 'S (sleeping)' 4242 "$ME"
  run_lab "$PRE" 900
  [ "$status" -eq 1 ]
  case $output in
    *tracer=4242*verdict=already-traced*) ;;
    *) false ;;
  esac
}

@test "preflight: Yama scope 1 blocks a caller without CAP_SYS_PTRACE and names the scope" {
  fake_self "$NOCAP"
  fake_yama 1
  fake_pid 900 'S (sleeping)' 0 "$ME"
  run_lab "$PRE" 900
  [ "$status" -eq 1 ]
  case $output in
    *verdict=blocked-yama*"ptrace_scope 1"*) ;;
    *) false ;;
  esac
}

@test "preflight: CAP_SYS_PTRACE overrides Yama scope 1 and 2 but not scope 3" {
  fake_self "$ROOTCAP"
  fake_pid 900 'S (sleeping)' 0 "$ME"
  fake_yama 1
  run_lab "$PRE" 900
  [ "$status" -eq 0 ]
  fake_yama 2
  run_lab "$PRE" 900
  [ "$status" -eq 0 ]
  fake_yama 3
  run_lab "$PRE" 900
  [ "$status" -eq 1 ]
  case $output in
    *verdict=blocked-yama*) ;;
    *) false ;;
  esac
}

@test "preflight: bit 19 of CapEff is exactly the top bit of the fifth hex digit from the right" {
  fake_pid 900 'S (sleeping)' 0 "$ME"
  fake_yama 1
  fake_self 0000000000070000
  run_lab "$PRE" 900
  [ "$status" -eq 1 ]
  fake_self 0000000000080000
  run_lab "$PRE" 900
  [ "$status" -eq 0 ]
  fake_self 00000000000F0000
  run_lab "$PRE" 900
  [ "$status" -eq 0 ]
  fake_self 000000000000FFFF
  run_lab "$PRE" 900
  [ "$status" -eq 1 ]
}

@test "preflight: scope 0 or no Yama file allows a same-user attach, another user is refused" {
  fake_self "$NOCAP"
  fake_pid 900 'S (sleeping)' 0 "$ME"
  fake_yama 0
  run_lab "$PRE" 900
  [ "$status" -eq 0 ]
  rm "$FAKE/sys/kernel/yama/ptrace_scope"
  run_lab "$PRE" 900
  [ "$status" -eq 0 ]
  case $output in
    *yama=absent*verdict=ok*) ;;
    *) false ;;
  esac
  fake_pid 901 'S (sleeping)' 0 "$((ME + 1))"
  run_lab "$PRE" 901
  [ "$status" -eq 1 ]
  case $output in
    *verdict=other-user*) ;;
    *) false ;;
  esac
}

@test "preflight: without a PID, scope 2 without CAP_SYS_PTRACE and scope 3 block running a new command" {
  fake_self "$NOCAP"
  fake_yama 1
  run_lab "$PRE"
  [ "$status" -eq 0 ]
  fake_yama 2
  run_lab "$PRE"
  [ "$status" -eq 1 ]
  case $output in
    *verdict=blocked-yama*"ptrace_scope 2"*) ;;
    *) false ;;
  esac
  fake_self "$ROOTCAP"
  run_lab "$PRE"
  [ "$status" -eq 0 ]
  fake_self "$NOCAP"
  fake_yama 3
  run_lab "$PRE"
  [ "$status" -eq 1 ]
  case $output in
    *verdict=blocked-yama*) ;;
    *) false ;;
  esac
}

@test "preflight: a zombie is refused and a D-state target gets a warning but still passes" {
  fake_self "$ROOTCAP"
  fake_yama 0
  fake_pid 910 'Z (zombie)' 0 "$ME"
  run_lab "$PRE" 910
  [ "$status" -eq 1 ]
  case $output in
    *verdict=zombie*) ;;
    *) false ;;
  esac
  fake_pid 911 'D (disk sleep)' 0 "$ME"
  run_lab "$PRE" 911
  [ "$status" -eq 0 ]
  case $output in
    *warn=uninterruptible-sleep*verdict=ok*) ;;
    *) false ;;
  esac
}

@test "preflight: an unknown PID is no-such-process and a non-numeric argument is a usage error" {
  fake_self "$ROOTCAP"
  run_lab "$PRE" 99999
  [ "$status" -eq 1 ]
  case $output in
    *verdict=no-such-process*) ;;
    *) false ;;
  esac
  run_lab "$PRE" 'abc'
  [ "$status" -eq 2 ]
  run_lab "$PRE" '12;id'
  [ "$status" -eq 2 ]
}

@test "triage: the incident fixture produces exactly the expected report" {
  run_lab "$TRI" "$FIX"
  [ "$status" -eq 0 ]
  expected=$(
    cat <<'EOF'
summary: calls=19 errors=6 pids=2 signals=1 unparsed=0
== syscalls by total time (s)
  futex              calls=1     errors=0    total=2.600500 max=2.600500
  fsync              calls=1     errors=0    total=2.500123 max=2.500123
  nanosleep          calls=2     errors=0    total=2.000290 max=1.000150
  execve             calls=1     errors=0    total=0.000412 max=0.000412
  clone              calls=1     errors=0    total=0.000090 max=0.000090
  connect            calls=3     errors=3    total=0.000089 max=0.000031
  openat             calls=4     errors=3    total=0.000057 max=0.000020
  socket             calls=1     errors=0    total=0.000022 max=0.000022
  write              calls=1     errors=0    total=0.000015 max=0.000015
  read               calls=2     errors=0    total=0.000009 max=0.000009
  +2 more
== errors by errno
  ENOENT       6
== failed path calls (errno syscall count path)
  ENOENT   connect    3 /run/cache/cache.sock
  ENOENT   openat     2 /etc/orders/orders.toml
  ENOENT   openat     1 /etc/ld.so.preload
== slow calls (>= 0.1 s: time pid syscall)
  2.600500 pid=4102 futex
  2.500123 pid=4101 fsync
  1.000150 pid=4101 nanosleep
  1.000140 pid=4101 nanosleep
== signals received
  SIGALRM    1
== process exits
  pid=4101 +++ exited with 1 +++
  pid=4102 +++ exited with 1 +++
EOF
  )
  [ "$output" = "$expected" ]
}

@test "triage: every awk on this machine produces the identical report" {
  run_lab "$TRI" "$FIX"
  [ "$status" -eq 0 ]
  want=$output
  n=0
  awks=$(lab_awks)
  while IFS= read -r flavor; do
    export AWK="$flavor"
    run_lab "$TRI" "$FIX"
    [ "$status" -eq 0 ]
    [ "$output" = "$want" ]
    n=$((n + 1))
  done <<<"$awks"
  unset AWK
  [ "$n" -ge 1 ]
}

@test "triage: -t raises the slow threshold and -n truncates with a +K more line" {
  run_lab "$TRI" -t 2 -n 3 "$FIX"
  [ "$status" -eq 0 ]
  case $output in
    *"== slow calls (>= 2 s: time pid syscall)"$'\n'"  2.600500 pid=4102 futex"$'\n'"  2.500123 pid=4101 fsync"$'\n'"== signals"*) ;;
    *) false ;;
  esac
  case $output in
    *"  nanosleep          calls=2"*$'\n'"  +9 more"$'\n'"== errors"*) ;;
    *) false ;;
  esac
}

@test "triage: the stderr format with [pid N], epoch stamps and a split call joins the halves" {
  log="$BATS_TEST_TMPDIR/stderr.log"
  {
    printf '[pid  7001] 1700000000.000100 openat(AT_FDCWD, "/nope", O_RDONLY) = -1 ENOENT (No such file or directory) <0.000010>\n'
    printf '[pid  7002] 1700000000.000200 poll([{fd=3, events=POLLIN}], 1, -1 <unfinished ...>\n'
    printf '[pid  7002] 1700000000.900300 <... poll resumed>) = 1 ([{fd=3, revents=POLLIN}]) <0.700100>\n'
  } >"$log"
  run_lab "$TRI" -t 0.5 "$log"
  [ "$status" -eq 0 ]
  case $output in
    *"summary: calls=2 errors=1 pids=2 signals=0 unparsed=0"*) ;;
    *) false ;;
  esac
  case $output in
    *"== slow calls (>= 0.5 s: time pid syscall)"$'\n'"  0.700100 pid=7002 poll"$'\n'"== signals"*) ;;
    *) false ;;
  esac
  case $output in
    *"ENOENT   openat     1 /nope"*) ;;
    *) false ;;
  esac
}

@test "triage: a resumed failure keeps the path of its unfinished half" {
  log="$BATS_TEST_TMPDIR/split.log"
  {
    printf '4200  openat(AT_FDCWD, "/var/lib/x y", O_RDONLY <unfinished ...>\n'
    printf '4200  <... openat resumed>)       = -1 EACCES (Permission denied) <0.000200>\n'
  } >"$log"
  run_lab "$TRI" "$log"
  [ "$status" -eq 0 ]
  case $output in
    *"EACCES   openat     1 /var/lib/x y"*) ;;
    *) false ;;
  esac
}

@test "triage: a log without -T or timestamps still counts calls and errors, with zero time" {
  printf 'openat(AT_FDCWD, "/root/x", O_RDONLY) = -1 EACCES (Permission denied)\nclose(3) = 0\n' >"$BATS_TEST_TMPDIR/plain.log"
  run_lab "$TRI" "$BATS_TEST_TMPDIR/plain.log"
  [ "$status" -eq 0 ]
  case $output in
    *"summary: calls=2 errors=1 pids=1 signals=0 unparsed=0"*"openat             calls=1     errors=1    total=0.000000 max=0.000000"*) ;;
    *) false ;;
  esac
}

@test "triage: an empty log prints definitive empty sections" {
  : >"$BATS_TEST_TMPDIR/empty.log"
  run_lab "$TRI" "$BATS_TEST_TMPDIR/empty.log"
  [ "$status" -eq 0 ]
  expected=$(
    cat <<'EOF'
summary: calls=0 errors=0 pids=0 signals=0 unparsed=0
== syscalls by total time (s)
  (none)
== errors by errno
  (none)
== failed path calls (errno syscall count path)
  (none)
== slow calls (>= 0.1 s: time pid syscall)
  (none)
== signals received
  (none)
== process exits
  (none)
EOF
  )
  [ "$output" = "$expected" ]
}

@test "triage: unrecognized lines are counted, not dropped silently" {
  printf 'strace: Process 5 attached\ngarbage line\n' >"$BATS_TEST_TMPDIR/junk.log"
  run_lab "$TRI" "$BATS_TEST_TMPDIR/junk.log"
  [ "$status" -eq 0 ]
  case $output in
    *"calls=0 errors=0 pids=1 signals=0 unparsed=2"*) ;;
    *) false ;;
  esac
}

@test "triage: usage errors exit 2 and name the problem" {
  run_lab "$TRI" -t abc "$FIX"
  [ "$status" -eq 2 ]
  run_lab "$TRI" -n 1x "$FIX"
  [ "$status" -eq 2 ]
  run_lab "$TRI" "$BATS_TEST_TMPDIR/does-not-exist.log"
  [ "$status" -eq 2 ]
  case $output in
    *"cannot read"*) ;;
    *) false ;;
  esac
  run_lab "$TRI" "$FIX" "$FIX"
  [ "$status" -eq 2 ]
}

@test "triage: reads standard input when no file is given" {
  run_lab_c '"$1" < "$2"' sh "$TRI" "$FIX"
  [ "$status" -eq 0 ]
  case $output in
    "summary: calls=19 errors=6 pids=2 signals=1 unparsed=0"*) ;;
    *) false ;;
  esac
}

@test "live: the real strace, if this machine has one, produces text the triage reads" {
  unset PROC_ROOT STRACE_BIN
  run_lab "$PRE"
  pre=$status
  if [ "$pre" -eq 127 ]; then
    case $output in
      *verdict=no-strace*) ;;
      *) false ;;
    esac
  else
    log="$BATS_TEST_TMPDIR/live.log"
    run_lab_c 'strace -f -T -tt -o "$1" /bin/cat /nonexistent-lab-file' sh "$log"
    if grep -q 'execve(' "$log" 2>/dev/null; then
      run_lab "$TRI" "$log"
      [ "$status" -eq 0 ]
      printf '%s\n' "$output" | grep -E 'ENOENT +(open|openat) +[0-9]+ /nonexistent-lab-file'
    else
      # ptrace was refused here (a sandbox, a seccomp profile, Yama scope 3): strace must say so
      printf '%s\n' "$output" | grep -i ptrace
      [ "$pre" -eq 0 ] || [ "$pre" -eq 1 ]
    fi
  fi
}

@test "portability: sh -c execs its last command in place in some shells and forks it in others" {
  if [ -r /proc/self/comm ]; then
    run_lab_c 'true; /bin/cat /proc/$$/comm'
    want='cat'
  else
    run_lab_c 'true; ps -o comm= -p $$'
    want='ps'
  fi
  [ "$status" -eq 0 ]
  got=${output##*/}
  case $(lab_shell_family) in
    zsh | zsh-sh | ksh93 | yash | busybox) [ "$got" = "$want" ] ;;
    mksh | posh) [ "$got" != "$want" ] ;;
    dash)
      # release-dependent: matrix: dash 0.5.12 forks the last command; measured on a host: dash 0.5.13.5 execs it in place
      [ "$got" = "$want" ] || [ "$got" = sh ] || [ "$got" = dash ]
      ;;
    bash)
      ver=$(lab_shell_version)
      major=${ver%%.*}
      rest=${ver#*.}
      minor=${rest%%[!0-9]*}
      if [ "$major" -ge 6 ] || { [ "$major" -eq 5 ] && [ "$minor" -ge 1 ]; }; then
        [ "$got" = "$want" ]
      else
        [ "$got" != "$want" ]
      fi
      ;;
    *) false ;;
  esac
}

@test "portability: a script with no shebang fails execv with ENOEXEC but every shell runs it" {
  script="$BATS_TEST_TMPDIR/noshebang"
  printf 'echo fallback-ok\n' >"$script"
  chmod +x "$script"
  run_lab_c 'exec "${CC:-cc}" -Wall -Wextra -Werror -o "$1" "$2"' sh "$BATS_TEST_TMPDIR/execprobe" "$BATS_TEST_DIRNAME/execprobe.c"
  [ "$status" -eq 0 ]
  run_lab_c '"$1" "$2"' sh "$BATS_TEST_TMPDIR/execprobe" "$script"
  [ "$status" -eq 1 ]
  [ "$output" = "execv: ENOEXEC" ]
  run_lab_c '"$1"' sh "$script"
  [ "$status" -eq 0 ]
  [ "$output" = "fallback-ok" ]
}
