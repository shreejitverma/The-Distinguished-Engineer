#!/usr/bin/env bats
# Tests for the Signals, Exit Codes, and Limits reference page.
# The C probe shows what the kernel and libc do; exit_status_map.sh shows what the shell under test makes of it.

setup_file() {
  "${CC:-cc}" -Wall -Wextra -Werror -O2 "$BATS_TEST_DIRNAME/limits_probe.c" -o "$BATS_FILE_TMPDIR/limits_probe"
}

setup() {
  load ../lib/lab
  PROBE="$BATS_FILE_TMPDIR/limits_probe"
  MAP="$BATS_TEST_DIRNAME/exit_status_map.sh"
}

# kv KEY: print the value of the KEY=value line in $output.
kv() {
  local line
  while IFS= read -r line; do
    case $line in
      "$1="*)
        printf '%s\n' "${line#*=}"
        return 0
        ;;
      *) ;;
    esac
  done <<<"$output"
  return 1
}

# expect_kv KEY WANT: fail unless the KEY=value line in $output holds WANT.
expect_kv() {
  local got
  got=$(kv "$1") || {
    echo "missing key $1 in: $output" >&2
    return 1
  }
  [ "$got" = "$2" ] || {
    echo "$1: got '$got', want '$2'" >&2
    return 1
  }
}

# expect_ge KEY MIN: fail unless the KEY=value line in $output is a number at least MIN.
expect_ge() {
  local got
  got=$(kv "$1") || {
    echo "missing key $1 in: $output" >&2
    return 1
  }
  [ "$got" -ge "$2" ] || {
    echo "$1: got '$got', want at least '$2'" >&2
    return 1
  }
}

# expect_getconf KEY [PATH]: fail unless the KEY=value line in $output matches getconf KEY [PATH].
expect_getconf() {
  local want
  want=$(getconf "$@") || return 1
  expect_kv "$1" "$want"
}

# signal_number NAME: the number the probe reports for NAME on this platform.
signal_number() {
  "$PROBE" signum "$1"
}

# signal_base: what the shell under test adds to a signal number to form $?.
signal_base() {
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | mksh | posh | busybox) echo 128 ;;
    ksh93) echo 256 ;;
    yash) echo 384 ;;
    *) return 1 ;;
  esac
}

@test "the kill utility's POSIX signal numbers are the same on every platform" {
  run "$PROBE" signals
  [ "$status" -eq 0 ]
  expect_kv HUP 1
  expect_kv INT 2
  expect_kv QUIT 3
  expect_kv ABRT 6
  expect_kv KILL 9
  expect_kv ALRM 14
  expect_kv TERM 15
}

@test "the other signal numbers are fixed by the platform, not by POSIX" {
  run "$PROBE" signals
  [ "$status" -eq 0 ]
  case $(uname -s) in
    Linux)
      expect_kv USR1 10
      expect_kv USR2 12
      expect_kv CHLD 17
      expect_kv CONT 18
      expect_kv STOP 19
      expect_kv TSTP 20
      ;;
    Darwin)
      expect_kv USR1 30
      expect_kv USR2 31
      expect_kv CHLD 20
      expect_kv CONT 19
      expect_kv STOP 17
      expect_kv TSTP 18
      ;;
    *) false ;;
  esac
}

@test "NSIG and the real-time range differ between Linux and macOS" {
  run "$PROBE" signals
  [ "$status" -eq 0 ]
  case $(uname -s) in
    Linux)
      expect_kv NSIG 65
      expect_kv SIGRTMAX 64
      rtmin=$(kv SIGRTMIN)
      # glibc reserves two signals for threads (34), musl three (35); the kernel itself starts at 32
      case $rtmin in
        34 | 35) ;;
        *) false ;;
      esac
      ;;
    Darwin)
      expect_kv NSIG 32
      expect_kv SIGRTMIN none
      expect_kv SIGRTMAX none
      ;;
    *) false ;;
  esac
}

@test "the kernel keeps 8 bits of an exit status, in bits 8 to 15 of the wait status" {
  run "$PROBE" wstatus exit 42
  [ "$status" -eq 0 ]
  expect_kv raw 0x2a00
  expect_kv class exited
  expect_kv code 42
  run "$PROBE" wstatus exit 255
  expect_kv raw 0xff00
  expect_kv code 255
  run "$PROBE" wstatus exit 256
  expect_kv raw 0x0000
  expect_kv code 0
  run "$PROBE" wstatus exit 300
  expect_kv raw 0x2c00
  expect_kv code 44
}

@test "death by a signal puts the signal number in the low 7 bits and nothing in the exit byte" {
  run "$PROBE" wstatus signal TERM
  [ "$status" -eq 0 ]
  expect_kv raw 0x000f
  expect_kv class killed
  expect_kv signal 15
  run "$PROBE" wstatus signal KILL
  expect_kv raw 0x0009
  expect_kv class killed
  expect_kv signal 9
}

@test "default actions observed by delivery: terminate, stop, and ignore" {
  local name num
  for name in HUP INT TERM USR1 USR2 ALRM PIPE VTALRM QUIT KILL; do
    num=$(signal_number "$name")
    run "$PROBE" wstatus signal "$name"
    [ "$status" -eq 0 ]
    expect_kv class killed
    expect_kv signal "$num"
  done
  num=$(signal_number STOP)
  run "$PROBE" wstatus signal STOP
  [ "$status" -eq 0 ]
  expect_kv class stopped
  expect_kv signal "$num"
  for name in CHLD URG WINCH CONT; do
    run "$PROBE" wstatus signal "$name"
    [ "$status" -eq 0 ]
    expect_kv class exited
    expect_kv code 77
  done
}

@test "SIGKILL and SIGSTOP cannot be given a disposition; SIGTERM and SIGUSR1 can" {
  run "$PROBE" catch KILL
  [ "$output" = "KILL=EINVAL" ]
  run "$PROBE" catch STOP
  [ "$output" = "STOP=EINVAL" ]
  run "$PROBE" catch TERM
  [ "$output" = "TERM=ok" ]
  run "$PROBE" catch USR1
  [ "$output" = "USR1=ok" ]
}

@test "a signal death shows up in \$? as a signal-number offset that depends on the shell" {
  local name num base want
  base=$(signal_base)
  for name in HUP TERM KILL USR1; do
    num=$(signal_number "$name")
    want=$((base + num))
    run_lab "$MAP" signal "$name"
    [ "$status" -eq 0 ]
    [ "$output" = "$want" ]
  done
}

@test "exit 143 and death by SIGTERM are the same \$? except in ksh93 and yash" {
  run_lab "$MAP" ambiguity "$PROBE"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | mksh | posh | busybox) [ "$output" = "signal=143 exit=143" ] ;;
    ksh93) [ "$output" = "signal=271 exit=143" ] ;;
    yash) [ "$output" = "signal=399 exit=143" ] ;;
    *) false ;;
  esac
}

@test "the shell passes 0 to 255 through exit and folds larger values modulo 256" {
  local pair given want
  for pair in 0:0 1:1 2:2 125:125 126:126 127:127 128:128 255:255 256:0 300:44; do
    given=${pair%%:*}
    want=${pair#*:}
    run_lab "$MAP" exit "$given"
    [ "$status" -eq 0 ]
    [ "$output" = "$want" ]
  done
}

@test "a missing command is 127; a file or directory that cannot be executed is 126" {
  mkdir "$BATS_TEST_TMPDIR/dir"
  : >"$BATS_TEST_TMPDIR/plain"
  chmod 644 "$BATS_TEST_TMPDIR/plain"
  run_lab "$MAP" path-status "$BATS_TEST_TMPDIR/missing"
  [ "$status" -eq 0 ]
  [ "$output" = 127 ]
  run_lab "$MAP" path-status "$BATS_TEST_TMPDIR/plain"
  [ "$status" -eq 0 ]
  [ "$output" = 126 ]
  run_lab "$MAP" path-status "$BATS_TEST_TMPDIR/dir"
  [ "$status" -eq 0 ]
  [ "$output" = 126 ]
}

@test "an argument of ARG_MAX bytes makes exec fail with E2BIG, and shells disagree on the status" {
  local size
  size=$(getconf ARG_MAX)
  # control: a 100000 byte argument is below both the Linux per-string limit (131072) and the macOS total (1 MiB)
  run_lab "$MAP" e2big 100000
  [ "$status" -eq 0 ]
  [ "$output" = $'held=100000\nstatus=0' ]
  run_lab "$MAP" e2big "$size"
  [ "$status" -eq 0 ]
  # the shell itself held the whole payload: the limit is the kernel's, applied at exec
  case $output in
    "held=$size"$'\n'status=*) ;;
    *) false ;;
  esac
  got=${output##*status=}
  case $(lab_shell_family) in
    bash | dash | ksh93 | mksh | yash | busybox) [ "$got" -eq 126 ] ;;
    zsh | zsh-sh) [ "$got" -eq 127 ] ;; # zsh maps only EACCES and ENOEXEC to 126 (Src/exec.c, execute)
    posh) [ "$got" -ne 0 ] ;;           # source reading gives 1 (errorf sets exstat = 1), not run: assert only failure
    *) false ;;
  esac
}

@test "the ulimit builtin reports the RLIMIT_NOFILE the kernel holds" {
  run "$PROBE" rlimit-nofile
  [ "$status" -eq 0 ]
  want=$output
  run_lab "$MAP" ulimit-n
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    posh) [ "$output" = "ulimit=absent" ] ;;
    bash | zsh | zsh-sh | dash | ksh93 | mksh | yash | busybox) [ "$output" = "$want" ] ;;
    *) false ;;
  esac
}

@test "kill -0 succeeds for a live process and fails for a reaped one" {
  run_lab "$MAP" kill0
  [ "$status" -eq 0 ]
  [ "$output" = "self=0 gone=nonzero" ]
}

@test "limits meet the POSIX minimums and match getconf" {
  run "$PROBE" limits "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  local name val
  # {_POSIX_ARG_MAX} 4096, {_POSIX_NAME_MAX} 14, {_POSIX_PATH_MAX} 256, {_POSIX_PIPE_BUF} 512, {_POSIX_NGROUPS_MAX} 8
  expect_ge ARG_MAX 4096
  expect_ge NAME_MAX 14
  expect_ge PATH_MAX 256
  expect_ge PIPE_BUF 512
  expect_ge NGROUPS_MAX 8
  # {_POSIX_CHILD_MAX} 25 and {_POSIX_OPEN_MAX} 20 apply when the limit is determinate; -1 means unlimited here
  for name in CHILD_MAX OPEN_MAX; do
    val=$(kv "$name")
    [ "$val" -eq -1 ] || [ "$val" -ge 20 ]
  done
  expect_getconf ARG_MAX
  expect_getconf NAME_MAX "$BATS_TEST_TMPDIR"
  expect_getconf PATH_MAX "$BATS_TEST_TMPDIR"
  expect_getconf PIPE_BUF "$BATS_TEST_TMPDIR"
}

@test "the platform values of PIPE_BUF, PATH_MAX, NAME_MAX, and ARG_MAX" {
  run "$PROBE" limits "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  expect_kv NAME_MAX 255
  case $(uname -s) in
    Linux)
      expect_kv PIPE_BUF 4096
      expect_kv PATH_MAX 4096
      expect_ge ARG_MAX 131072
      ;;
    Darwin)
      expect_kv PIPE_BUF 512
      expect_kv PATH_MAX 1024
      expect_kv ARG_MAX 1048576
      ;;
    *) false ;;
  esac
}

@test "a path of PATH_MAX-1 bytes resolves and one of PATH_MAX bytes fails with ENAMETOOLONG" {
  run "$PROBE" pathlen "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  expect_kv at_limit_minus_1 ok
  expect_kv at_limit ENAMETOOLONG
}

@test "a file name of NAME_MAX bytes is created and one of NAME_MAX+1 bytes fails with ENAMETOOLONG" {
  run "$PROBE" namelen "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  expect_kv NAME_MAX 255
  expect_kv at_limit ok
  expect_kv over_limit ENAMETOOLONG
}
