#!/usr/bin/env bats
# shellcheck disable=SC2016 # the code strings belong to the shell under test
# Lab for "System Calls and strace".
# Portable tests build sysprobe.c and check the system call boundary on any Unix.
# strace tests need Linux: there they require strace to be installed (a missing strace fails);
# elsewhere they assert that strace-lab.sh reports strace as absent.

setup() {
  load ../lib/lab
  LAB=$BATS_TEST_DIRNAME
  probe=$BATS_TEST_TMPDIR/sysprobe
  "${CC:-cc}" -std=gnu99 -Wall -Wextra -Wno-deprecated-declarations -o "$probe" "$LAB/sysprobe.c"
  truebin=/usr/bin/true
  [ -x "$truebin" ] || truebin=/bin/true
  [ -x "$truebin" ]
}

is_linux() {
  local os
  os=$(uname -s)
  [ "$os" = Linux ]
}

# assert_no_strace: on a host without strace the wrapper must say so with status 127.
assert_no_strace() {
  run_lab "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/out" true
  [ "$status" -eq 127 ]
  [[ $output == *"strace is not installed"* ]]
}

@test "libc close(-1) returns -1 and sets errno; the raw kernel call returns -EBADF" {
  run_lab_c '"$0" raw-close' "$probe"
  [ "$status" -eq 0 ]
  [[ $output == *"libc_ret=-1 libc_errno=9 ebadf=9"* ]]
  expect=unsupported
  if is_linux; then
    case $(uname -m) in
      x86_64 | aarch64) expect=-9 ;;
      *) expect=unsupported ;;
    esac
  fi
  [[ $output == *"raw_ret=$expect"* ]]
}

@test "an unknown system call number is ENOSYS on Linux and SIGSYS on macOS" {
  run_lab_c '"$0" enosys' "$probe"
  [ "$status" -eq 0 ]
  case $(uname -s) in
    Linux)
      seccomp=$(sed -n 's/^Seccomp:[[:space:]]*//p' /proc/self/status)
      if [ "$output" = "outcome=returned ret=-1 errno=38 enosys=38" ]; then
        true
      elif [ "$seccomp" = 2 ] && [ "$output" = "outcome=returned ret=-1 errno=1 enosys=38" ]; then
        # A seccomp filter (a container default profile) can turn the unknown number into EPERM.
        true
      else
        false
      fi
      ;;
    Darwin) [ "$output" = "outcome=signal sigsys=yes" ] ;;
    *) false ;;
  esac
}

@test "syscall() reaches the kernel for getpid and write" {
  run_lab_c '"$0" pid' "$probe"
  [ "$status" -eq 0 ]
  [[ $output =~ ^pid=[0-9]+$ ]]
  [ "$output" != "pid=4242" ]
  run_lab_c '"$0" raw-write' "$probe"
  [ "$status" -eq 0 ]
  [[ $output == *"raw-write"* ]]
  [[ $output == *"syscall_write_ret=10"* ]]
}

@test "a signal handler without SA_RESTART makes a blocked read fail with EINTR" {
  run_lab_c '"$0" eintr' "$probe"
  [ "$status" -eq 0 ]
  [ "$output" = "restart=0 read_ret=-1 errno_is_eintr=yes handler_runs=1" ]
}

@test "with SA_RESTART the same blocked read is restarted and returns the data" {
  run_lab_c '"$0" eintr-restart' "$probe"
  [ "$status" -eq 0 ]
  [ "$output" = "restart=1 read_ret=1 errno_is_eintr=no handler_runs=1" ]
}

@test "a write interrupted after a partial transfer returns the short count, not EINTR" {
  run_lab_c '"$0" write-eintr' "$probe"
  [ "$status" -eq 0 ]
  [[ $output =~ ^requested=1048576\ wrote=[0-9]+\ partial=yes\ errno_is_eintr=no$ ]]
}

@test "a non-blocking write to a pipe is short, and the next one fails with EAGAIN" {
  run_lab_c '"$0" short-write' "$probe"
  [ "$status" -eq 0 ]
  [ "$output" = "requested=4194304 first_short=yes first_positive=yes second_ret=-1 second_eagain=yes" ]
}

@test "the vDSO is mapped on Linux and absent elsewhere" {
  run_lab_c '"$0" vdso' "$probe"
  [ "$status" -eq 0 ]
  if is_linux; then
    [ "$output" = "vdso=present" ]
  else
    [ "$output" = "vdso=not-linux" ]
  fi
}

@test "bench prints per-call costs of a real system call and of clock_gettime" {
  run_lab_c '"$0" bench 20000' "$probe"
  [ "$status" -eq 0 ]
  [[ $output =~ ^calls=20000\ getppid_ns=[0-9]+\ clock_gettime_ns=[0-9]+\ sink_nonneg=yes$ ]]
}

@test "an unknown probe mode exits with status 64" {
  run_lab_c '"$0" bogus 2>/dev/null' "$probe"
  [ "$status" -eq 64 ]
}

@test "spawn runs the program N times without strace" {
  run_lab_c '"$0" spawn 2 "$1"' "$probe" "$truebin"
  [ "$status" -eq 0 ]
  [ "$output" = "spawned=2" ]
}

@test "strace decodes write(2): name, fd, string, length and return value" {
  if ! is_linux; then
    assert_no_strace
    return 0
  fi
  run_lab "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/out" -e trace=write "$probe" hello
  [ "$status" -eq 0 ]
  grep -qF 'write(1, "hello\n", 6)' "$BATS_TEST_TMPDIR/out"
  grep -qF '= 6' "$BATS_TEST_TMPDIR/out"
}

@test "strace -y shows the path behind a file descriptor" {
  if ! is_linux; then
    assert_no_strace
    return 0
  fi
  run_lab_c '"$0" "$1" -y -e trace=write "$2" hello >"$3"' "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/out" "$probe" "$BATS_TEST_TMPDIR/redirected.txt"
  [ "$status" -eq 0 ]
  grep -qF '/redirected.txt>, "hello\n", 6)' "$BATS_TEST_TMPDIR/out"
}

@test "strace exits with the status of the traced command" {
  if ! is_linux; then
    assert_no_strace
    return 0
  fi
  run_lab "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/out" sh -c 'exit 7'
  [ "$status" -eq 7 ]
}

@test "strace -Z keeps only failed calls" {
  if ! is_linux; then
    assert_no_strace
    return 0
  fi
  printf 'data\n' >"$BATS_TEST_TMPDIR/present"
  run_lab "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/all" -e trace=%file cat "$BATS_TEST_TMPDIR/present"
  [ "$status" -eq 0 ]
  grep -qE '\) += [0-9]+$' "$BATS_TEST_TMPDIR/all"
  run_lab "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/failed" -Z -e trace=%file cat "$BATS_TEST_TMPDIR/present"
  [ "$status" -eq 0 ]
  if grep -qE '\) += [0-9]+$' "$BATS_TEST_TMPDIR/failed"; then false; fi
  run_lab "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/missing" -Z -e trace=%file cat "$BATS_TEST_TMPDIR/absent"
  [ "$status" -eq 1 ]
  grep -qF 'ENOENT (No such file or directory)' "$BATS_TEST_TMPDIR/missing"
}

@test "strace -c prints a summary table and suppresses the per-call lines" {
  if ! is_linux; then
    assert_no_strace
    return 0
  fi
  printf 'data\n' >"$BATS_TEST_TMPDIR/present"
  run_lab "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/out" -f -c cat "$BATS_TEST_TMPDIR/present"
  [ "$status" -eq 0 ]
  grep -q 'calls' "$BATS_TEST_TMPDIR/out"
  grep -q 'execve' "$BATS_TEST_TMPDIR/out"
  if grep -qF 'execve(' "$BATS_TEST_TMPDIR/out"; then false; fi
}

@test "strace -f follows children; without -f only the first process is seen" {
  if ! is_linux; then
    assert_no_strace
    return 0
  fi
  run_lab "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/plain" -e trace=execve "$probe" spawn 2 "$truebin"
  [ "$status" -eq 0 ]
  count=$(grep -c "execve(" "$BATS_TEST_TMPDIR/plain")
  [ "$count" -eq 1 ]
  run_lab "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/follow" -f -e trace=execve "$probe" spawn 2 "$truebin"
  [ "$status" -eq 0 ]
  count=$(grep -c "execve(" "$BATS_TEST_TMPDIR/follow")
  [ "$count" -eq 3 ]
}

@test "strace --inject with error= makes a working open fail with the chosen errno" {
  if ! is_linux; then
    assert_no_strace
    return 0
  fi
  printf 'data\n' >"$BATS_TEST_TMPDIR/target"
  run_lab_c 'cat "$0"' "$BATS_TEST_TMPDIR/target"
  [ "$status" -eq 0 ]
  [ "$output" = "data" ]
  run_lab "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/out" -P "$BATS_TEST_TMPDIR/target" --inject=file:error=EACCES:syscall=getppid cat "$BATS_TEST_TMPDIR/target"
  [ "$status" -eq 1 ]
  [[ $output == *"Permission denied"* ]]
}

@test "strace --inject with retval= changes what the program sees from getpid" {
  if ! is_linux; then
    assert_no_strace
    return 0
  fi
  run_lab_c '"$0" pid' "$probe"
  [ "$status" -eq 0 ]
  [ "$output" != "pid=4242" ]
  run_lab "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/out" --inject=getpid:retval=4242:syscall=getppid "$probe" pid
  [ "$status" -eq 0 ]
  [ "$output" = "pid=4242" ]
}

@test "TracerPid shows a tracer for the traced shell only, and for children only with -f" {
  if ! is_linux; then
    assert_no_strace
    return 0
  fi
  lab_shell_words
  words=("${LAB_SHELL_WORDS[@]}")
  run_lab "$LAB/tracerpid.sh" self
  [ "$output" = "tracerpid=0" ]
  run_lab "$LAB/tracerpid.sh" child
  [ "$output" = "tracerpid=0" ]
  run_lab "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/o1" "${words[@]}" "$LAB/tracerpid.sh" self
  [ "$status" -eq 0 ]
  [[ $output =~ ^tracerpid=[1-9][0-9]*$ ]]
  run_lab "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/o2" "${words[@]}" "$LAB/tracerpid.sh" child
  [ "$status" -eq 0 ]
  [ "$output" = "tracerpid=0" ]
  run_lab "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/o3" -f "${words[@]}" "$LAB/tracerpid.sh" child
  [ "$status" -eq 0 ]
  [[ $output =~ ^tracerpid=[1-9][0-9]*$ ]]
}

@test "a process can have only one tracer: strace under strace -f fails with EPERM" {
  if ! is_linux; then
    assert_no_strace
    return 0
  fi
  run_lab "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/outer" -f strace -o "$BATS_TEST_TMPDIR/inner" true
  [ "$status" -ne 0 ]
  [[ $output == *"Operation not permitted"* ]]
}
