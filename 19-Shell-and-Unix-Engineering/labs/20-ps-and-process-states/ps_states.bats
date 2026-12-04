#!/usr/bin/env bats
# Tests for ps and Process States: induce each state, then check what ps and /proc report.
# ps differs by implementation (procps-ng, BusyBox, macOS), so expectations branch on psdemo.sh flavor.

setup() {
  load ../lib/lab
  DEMO="$BATS_TEST_DIRNAME/psdemo.sh"
  export TMPDIR="$BATS_TEST_TMPDIR"
  PS_PROBE="$BATS_TEST_TMPDIR/ps_probe"
  export PS_PROBE
  "${CC:-cc}" -Wall -Wextra -Wno-deprecated-declarations -o "$PS_PROBE" "$BATS_TEST_DIRNAME/ps_probe.c"
}

# detect_flavor: set FLAVOR to procps, busybox, or macos (what ps is), failing on anything else.
detect_flavor() {
  run_lab "$DEMO" flavor
  [ "$status" -eq 0 ]
  FLAVOR=$output
  case $FLAVOR in
    procps | busybox | macos) ;;
    *) false ;;
  esac
}

# field KEY: print the value of the key=value line KEY from the last run's output.
field() {
  local line
  for line in "${lines[@]}"; do
    case $line in
      "$1="*)
        printf '%s\n' "${line#*=}"
        return 0
        ;;
      *) ;;
    esac
  done
  return 1
}

expect_field() {
  local actual
  actual=$(field "$1") || return 1
  [ "$actual" = "$2" ]
}

@test "the ps flavor matches the kernel: macos on Darwin, procps or busybox on Linux" {
  detect_flavor
  run_lab_c 'uname -s'
  [ "$status" -eq 0 ]
  case $output in
    Darwin) [ "$FLAVOR" = macos ] ;;
    Linux) [ "$FLAVOR" = procps ] || [ "$FLAVOR" = busybox ] ;;
    *) false ;;
  esac
}

@test "a process blocked in sleep(1) is state S" {
  run_lab "$DEMO" sleeping
  [ "$status" -eq 0 ]
  expect_field mode sleeping
  expect_field state S
}

@test "a process spinning in a shell loop is state R" {
  run_lab "$DEMO" running
  [ "$status" -eq 0 ]
  expect_field state R
}

@test "SIGSTOP moves a process to state T" {
  run_lab "$DEMO" stopped
  [ "$status" -eq 0 ]
  expect_field state T
}

@test "SIGCONT moves a stopped process back to S" {
  run_lab "$DEMO" continued
  [ "$status" -eq 0 ]
  expect_field stopped T
  expect_field resumed S
}

@test "a child its parent never waits for is state Z, and each ps marks its command differently" {
  detect_flavor
  run_lab "$DEMO" zombie
  [ "$status" -eq 0 ]
  expect_field state Z
  case $FLAVOR in
    procps)
      # procps-ng 4.0.5 and later append <defunct> to comm; 4.0.4 (Debian 13) marks only args, as [sleep] <defunct>.
      c=$(field comm)
      [ "$c" = 'sleep <defunct>' ] || { [ "$c" = sleep ] && expect_field args '[sleep] <defunct>'; }
      ;;
    macos) expect_field comm '<defunct>' ;;
    busybox) expect_field comm sleep ;;
    *) false ;;
  esac
}

@test "reading /proc/PID/stat past the LAST ') ' finds the state; splitting on blanks does not" {
  detect_flavor
  run_lab "$DEMO" named 'a) R 9 (b'
  [ "$status" -eq 0 ]
  expect_field ps_state S
  case $FLAVOR in
    procps | busybox)
      expect_field proc_state S
      expect_field naive_state R
      expect_field proc_comm 'a) R 9 (b'
      expect_field ps_comm 'a) R 9 (b'
      ;;
    macos)
      expect_field proc_state n/a
      expect_field ps_comm /bin/sh
      ;;
    *) false ;;
  esac
}

@test "comm is the first 15 bytes of the script name on Linux, and the interpreter path on macOS" {
  detect_flavor
  run_lab "$DEMO" named a_really_long_script_name_x
  [ "$status" -eq 0 ]
  case $FLAVOR in
    procps | busybox)
      expect_field proc_comm a_really_long_s
      expect_field ps_comm a_really_long_s
      ;;
    macos)
      expect_field ps_comm /bin/sh
      ;;
    *) false ;;
  esac
}

@test "a process that rewrites its argv changes args everywhere, but changes comm only on macOS" {
  detect_flavor
  run_lab "$DEMO" title
  [ "$status" -eq 0 ]
  case $FLAVOR in
    procps)
      expect_field ps_args RENAMED-TITLE
      expect_field ps_comm ps_probe
      expect_field proc_comm ps_probe
      ;;
    busybox)
      # BusyBox read_cmdline prefixes {comm} when the basename of argv[0] no longer matches comm.
      expect_field ps_args '{ps_probe} RENAMED-TITLE'
      expect_field ps_comm ps_probe
      expect_field proc_comm ps_probe
      ;;
    macos)
      expect_field ps_args RENAMED-TITLE
      expect_field ps_comm RENAMED-TITLE
      ;;
    *) false ;;
  esac
}

@test "the parent in vfork is D on Linux (a killable kernel wait) and S on macOS" {
  detect_flavor
  run_lab "$DEMO" vfork
  [ "$status" -eq 0 ]
  stat=$(field parent_stat)
  case $FLAVOR in
    procps | busybox) [ "${stat%"${stat#?}"}" = D ] ;;
    macos) [ "${stat%"${stat#?}"}" = S ] ;;
    *) false ;;
  esac
}

@test "ps -p selects a live pid with status 0, and BusyBox ps has no -p at all" {
  detect_flavor
  run_lab_c 'ps -p $$ >/dev/null 2>&1; echo $?'
  [ "$status" -eq 0 ]
  case $FLAVOR in
    procps | macos) [ "$output" = 0 ] ;;
    busybox) [ "$output" != 0 ] ;;
    *) false ;;
  esac
}

@test "ps -p for a pid that is gone exits 1 on procps and macOS, the liveness idiom" {
  detect_flavor
  case $FLAVOR in
    procps | macos)
      # shellcheck disable=SC2016 # expand the variables in the shell under test
      run_lab_c '/bin/sleep 0 & p=$!; wait "$p"; ps -p "$p" >/dev/null 2>&1; echo $?'
      [ "$status" -eq 0 ]
      [ "$output" = 1 ]
      ;;
    busybox)
      run_lab_c 'ps -p 1 >/dev/null 2>&1; echo $?'
      [ "$status" -eq 0 ]
      [ "$output" != 0 ]
      ;;
    *) false ;;
  esac
}

@test "an unknown -o keyword is a usage error with a non-zero status" {
  run_lab_c 'ps -A -o pid,nosuchkeyword >/dev/null 2>&1'
  [ "$status" -ne 0 ]
}

@test "the parameter expansion that finds the state after the last ') ' works in this shell" {
  # A synthetic /proc/PID/stat line whose comm is "a) R 9 (b": field 3 by blanks is R, the real state is S.
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'line="123 (a) R 9 (b) S 1 2 3"; rest=${line##*") "}; printf "%s %s\n" "${rest%% *}" "$(echo "$line" | awk "{ print \$3 }")"'
  [ "$status" -eq 0 ]
  [ "$output" = "S R" ]
}
