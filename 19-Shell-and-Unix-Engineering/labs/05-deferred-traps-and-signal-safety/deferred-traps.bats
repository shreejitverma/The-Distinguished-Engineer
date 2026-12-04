#!/usr/bin/env bats
# Deferred trap actions: when the shell runs a trap, and the C rules that force the deferral.
# trap-probe.sh exercises the shell under test; sigsafe.c is compiled once and exercises the kernel and libc.
# Families without a local measurement are asserted from the specification or the source and flagged
# in the note's report; the matrix decides.

setup_file() {
  "${CC:-cc}" -std=c11 -O2 -Wall -Wextra -Werror -o "$BATS_FILE_TMPDIR/sigsafe" "$BATS_TEST_DIRNAME/sigsafe.c"
}

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/trap-probe.sh"
  SIGSAFE="$BATS_FILE_TMPDIR/sigsafe"
  export PROBE_DIR="$BATS_TEST_TMPDIR"
}

# --- the shell defers the action to a safe point -----------------------------------------------

@test "a trap action does not run until the foreground command has been reaped (POSIX XCU 2.12)" {
  run_lab "$PROBE" foreground
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' 'trap: child reaped' 'foreground: returned')" ]
}

@test "zsh with TRAPS_ASYNC runs the action while the foreground child is still alive" {
  run_lab "$PROBE" foreground-async
  case $(lab_shell_family) in
    zsh | zsh-sh)
      [ "$status" -eq 0 ]
      [ "$output" = "$(printf '%s\n' 'trap: child alive' 'foreground: returned')" ]
      ;;
    bash | yash | busybox | posh | mksh | ksh93 | dash)
      [ "$status" -eq 3 ]
      [[ $output == *"foreground-async needs zsh"* ]]
      ;;
    *) false ;;
  esac
}

@test "kill to self runs the trap before the next command" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'trap "echo trap-ran" USR1; kill -s USR1 $$; echo after'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' 'trap-ran' 'after')" ]
}

@test "a loop made only of builtins still runs the trap at a statement boundary" {
  run_lab "$PROBE" loop
  [ "$status" -eq 0 ]
  [ "$output" = "loop: left after the trap" ]
}

@test "dollar-question after a trap action normally preserves the foreground status" {
  run_lab "$PROBE" status
  [ "$status" -eq 0 ]
  family=$(lab_shell_family)
  version=$(lab_shell_version)
  case $family:$version in
    ksh93:*93u+m/1.0.10*)
      [ "$output" = "after trap: status=3" ]
      ;;
    *)
      [ "$output" = "after trap: status=7" ]
      ;;
  esac
}

@test "with no trap the default action ends the shell at once, with no deferral" {
  run_lab "$PROBE" default
  [ "$status" -gt 128 ]
  [ -z "$output" ]
}

# --- wait and read are the interruption points -------------------------------------------------

@test "wait returns early for a trapped signal, then the trap runs (POSIX XCU 2.12)" {
  run_lab "$PROBE" wait
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    ksh93)
      # ksh93 returns 1 from an interrupted wait instead of a status above 128
      [ "$output" = "$(printf '%s\n' 'trap: ran' 'wait: status>128 is no (1)' 'wait: child still running')" ]
      ;;
    bash | zsh | zsh-sh | yash | busybox | posh | mksh | dash)
      [[ $output == "trap: ran"$'\n'"wait: status>128 is yes ("*")"$'\n'"wait: child still running" ]]
      ;;
    *) false ;;
  esac
}

# read_bash_status MODE VERSION SIGNAL: print the expected read status for the selected bash.
# Bash 4.3 made trapped signals interrupt read in POSIX mode (NEWS).
read_bash_status() {
  local mode=$1 version=$2 signal=$3
  case $mode:$version in
    posix:4.[3-9]* | posix:5.*) printf '%s\n' "$((128 + signal))" ;;
    *) printf '0\n' ;;
  esac
}

@test "a trapped signal while read blocks: restart or return early depends on the shell" {
  family=$(lab_shell_family)
  if [ "$family" = bash ]; then
    run_lab_c 'if [ -o posix ]; then echo posix; else echo default; fi; kill -l USR1'
    [ "$status" -eq 0 ]
    version=$(lab_shell_version)
    expected_status=$(read_bash_status "${lines[0]}" "$version" "${lines[1]}")
  fi
  run_lab "$PROBE" read
  [ "$status" -eq 0 ]
  case $family in
    bash)
      if [ "$expected_status" -eq 0 ]; then
        [ "$output" = "$(printf '%s\n' 'trap: ran' 'read: status=0 line=<late>')" ]
      else
        [ "$output" = "$(printf '%s\n' 'trap: ran' "read: status=$expected_status line=<>")" ]
      fi
      ;;
    zsh | zsh-sh)
      [ "$output" = "$(printf '%s\n' 'trap: ran' 'read: status=0 line=<late>')" ]
      ;;
    dash)
      # read returns failure with no data
      [ "$output" = "$(printf '%s\n' 'trap: ran' 'read: status=1 line=<>')" ]
      ;;
    ksh93)
      [[ $output == "trap: ran"$'\n'"read: status="[0-9][0-9][0-9]" line=<>" ]]
      ;;
    yash | busybox | posh | mksh)
      # not measured on these shells: either outcome is legal, but the trap runs once and the pair is consistent
      [[ $output == "trap: ran"$'\n'"read: status=0 line=<late>" || $output == "trap: ran"$'\n'"read: status="[1-9]*" line=<>" ]]
      ;;
    *) false ;;
  esac
}

@test "bash POSIX mode makes read interruptible by a trapped signal from bash 4.3 on" {
  case $(lab_shell_family) in
    bash)
      run_lab_c 'kill -l USR1'
      [ "$status" -eq 0 ]
      version=$(lab_shell_version)
      expected_status=$(read_bash_status posix "$version" "$output")
      run_lab "$PROBE" read-posix
      [ "$status" -eq 0 ]
      if [ "$expected_status" -eq 0 ]; then
        [ "$output" = "$(printf '%s\n' 'trap: ran' 'read: status=0 line=<late>')" ]
      else
        [ "$output" = "$(printf '%s\n' 'trap: ran' "read: status=$expected_status line=<>")" ]
      fi
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      run_lab "$PROBE" read-posix
      [ "$status" -eq 3 ]
      [[ $output == *"read-posix needs bash"* ]]
      ;;
    *) false ;;
  esac
}

@test "looping wait while the child lives recovers the real exit status after an interrupted wait" {
  run_lab "$PROBE" wait-loop
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | ksh93 | dash)
      [ "$output" = "$(printf '%s\n' 'trap: ran' 'wait-loop: status=5 rounds=2')" ]
      ;;
    yash | busybox | posh | mksh)
      # not measured on these shells: the real status must still come out; one or two rounds depending on the wake-up
      [[ $output == "trap: ran"$'\n'"wait-loop: status=5 rounds="[12] ]]
      ;;
    *) false ;;
  esac
}

# --- pending state is a flag, not a queue, in most shells --------------------------------------

@test "three deliveries between two safe points run the action once, except in zsh which queues each" {
  run_lab "$PROBE" coalesce
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh | zsh-sh) [ "$output" = "deliveries=3 runs=3" ] ;;
    bash | dash | ksh93 | busybox | yash | posh | mksh) [ "$output" = "deliveries=3 runs=1" ] ;;
    *) false ;;
  esac
}

@test "a second signal during a trap action runs inside or after the first action, depending on the shell" {
  run_lab "$PROBE" nested
  [ "$status" -eq 0 ]
  standard=$(printf '%s\n' 'usr1: begin' 'usr2: ran' 'usr1: end' 'main: returned')
  case $(lab_shell_family) in
    bash)
      case $(lab_shell_version) in
        3.2*)
          # bash 3.2 clears pending_traps[SIGUSR1] only after the action, so the nested pass reruns it
          [ "$output" = "$(printf '%s\n' 'usr1: begin' 'usr1: begin' 'usr1: end' 'usr2: ran' 'usr1: end' 'main: returned')" ]
          ;;
        4.[0-2]*)
          # not measured on this version: only the weak properties are asserted
          runs=$(printf '%s\n' "$output" | grep -c -x 'usr2: ran')
          [ "$runs" -eq 1 ]
          [ "${output##*$'\n'}" = "main: returned" ]
          ;;
        4.[3-9]* | 5.*) [ "$output" = "$standard" ] ;;
        *) false ;;
      esac
      ;;
    yash)
      [ "$output" = "$(printf '%s\n' 'usr1: begin' 'usr1: end' 'usr2: ran' 'main: returned')" ]
      ;;
    zsh | zsh-sh | dash | ksh93 | busybox | posh | mksh) [ "$output" = "$standard" ] ;;
    *) false ;;
  esac
}

@test "bash 5.3 exposes the number of the signal being trapped in BASH_TRAPSIG" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'trap "echo sig=\${BASH_TRAPSIG-unset}" USR1; kill -s USR1 $$'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash)
      case $(lab_shell_version) in
        5.3*)
          run_lab_c 'kill -l USR1'
          number=$output
          # shellcheck disable=SC2016 # the expansion belongs to the shell under test
          run_lab_c 'trap "echo sig=\${BASH_TRAPSIG-unset}" USR1; kill -s USR1 $$'
          [ "$output" = "sig=$number" ]
          ;;
        3.* | 4.* | 5.[0-2]*) [ "$output" = "sig=unset" ] ;;
        *) false ;;
      esac
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) [ "$output" = "sig=unset" ] ;;
    *) false ;;
  esac
}

# --- the C rules underneath --------------------------------------------------------------------

@test "a handler that only sets a flag leaves the work to the next safe point" {
  run "$SIGSAFE" deferred
  [ "$status" -eq 0 ]
  expected=$(printf '%s\n' \
    'command 1 starts' 'command 1 ends, flag=0' \
    'command 2 starts' 'command 2 ends, flag=0' \
    'command 3 starts' 'command 3 ends, flag=1' 'trap action runs here' \
    'command 4 starts' 'command 4 ends, flag=0')
  [ "$output" = "$expected" ]
}

@test "a handler that does not save errno corrupts the interrupted code's errno" {
  run "$SIGSAFE" errno-bad
  [ "$status" -eq 0 ]
  [ "$output" = "handler ran=1, errno is EBADF" ]
}

@test "a handler that saves and restores errno leaves it intact" {
  run "$SIGSAFE" errno-good
  [ "$status" -eq 0 ]
  [ "$output" = "handler ran=1, errno is ENOENT" ]
}

@test "testing a flag and then calling pause loses a signal that lands in between" {
  run "$SIGSAFE" naive-wait
  [ "$status" -eq 0 ]
  [ "$output" = "naive: flag=1, woken by the watchdog alarm=1, waited at least 0.9 s=1" ]
}

@test "blocking the signal around the flag test and using sigsuspend cannot lose it" {
  run "$SIGSAFE" mask-wait
  [ "$status" -eq 0 ]
  [ "$output" = "mask: flag=1, watchdog alarm fired=0" ]
}

@test "standard signals raised three times while blocked run the handler once" {
  run "$SIGSAFE" coalesce
  [ "$status" -eq 0 ]
  [ "$output" = "raised 3, handler ran 1" ]
}

@test "an empty sa_mask lets a second signal nest, a full sa_mask makes it wait" {
  run "$SIGSAFE" nest-open
  [ "$status" -eq 0 ]
  [ "$output" = "event order: 12eE (1/E = usr1 enter/exit, 2/e = usr2 enter/exit)" ]
  run "$SIGSAFE" nest-full
  [ "$status" -eq 0 ]
  [ "$output" = "event order: 1E2e (1/E = usr1 enter/exit, 2/e = usr2 enter/exit)" ]
}
