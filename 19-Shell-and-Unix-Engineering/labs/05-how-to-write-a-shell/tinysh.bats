#!/usr/bin/env bats
# shellcheck disable=SC2016 # the command lines under test are shell code in single quotes on purpose
# tinysh is a teaching shell written in C (tinysh.c, under 1000 lines).
# The tests run the same command line under the shell under test (LAB_SHELL) and under tinysh,
# and compare both with the result POSIX requires.
# Every command is launched through run_lab_c, so tinysh itself is started by the shell under test.

setup() {
  load ../lib/lab
  lab=$BATS_TEST_DIRNAME
  tinysh=$BATS_TEST_TMPDIR/tinysh
  cd "$BATS_TEST_TMPDIR" || return 1
  run_lab "$lab/build.sh" "$lab/tinysh.c" "$tinysh"
  if [ "$status" -ne 0 ]; then
    printf '%s\n' "$output" >&2
    return 1
  fi
}

# ref LINE: run LINE as shell code in the shell under test.
ref() {
  run_lab_c "$1"
}

# tiny LINE: run LINE in tinysh, started by the shell under test (exec leaves no extra process).
tiny() {
  run_lab_c 'exec "$@"' lab "$tinysh" -c "$1"
}

# expect STATUS OUTPUT: compare the last run with the expected status and output.
expect() {
  if [ "$status" -ne "$1" ] || [ "$output" != "$2" ]; then
    printf 'expected status %s output [%s]\n' "$1" "$2" >&2
    printf 'actual   status %s output [%s]\n' "$status" "$output" >&2
    return 1
  fi
}

# check LINE OUTPUT STATUS: the shell under test and tinysh both produce OUTPUT and STATUS.
check() {
  ref "$1"
  expect "$3" "$2" || return 1
  tiny "$1"
  expect "$3" "$2"
}

@test "a sequential list runs in order" {
  check 'echo a; echo b' $'a\nb' 0
}

@test "&& and || have equal precedence and are left associative (POSIX XCU 2.9.3)" {
  check 'false && echo foo || echo bar' bar 0
  check 'true || echo foo && echo bar' bar 0
}

@test "a pipeline connects stdout to stdin and ends when the writer closes" {
  check 'echo hello | tr a-z A-Z' HELLO 0
}

@test "a pipeline reports the status of its last command" {
  check 'false | true; echo $?; true | false; echo $?' $'0\n1' 0
}

@test "! negates the status of a pipeline" {
  check '! true; echo $?; ! false; echo $?' $'1\n0' 0
}

@test "exit ends the shell with the given status and skips what follows" {
  check 'echo a; exit 4; echo b' a 4
}

@test "dollar-question tracks the previous pipeline" {
  check 'false; echo $?; true; echo $?' $'1\n0' 0
}

@test "single quotes keep text literal and double quotes still expand" {
  check 'x=1; echo "[$x]" '\''$x'\'' "\$x"' '[1] $x $x' 0
}

@test "redirections apply left to right: 2>&1 >f sends stderr to the old stdout" {
  check 'sh -c "echo out; echo err >&2" 2>&1 >f; cat f' $'err\nout' 0
}

@test "a numbered descriptor can be opened and duplicated onto stdout" {
  check 'echo hi 3>f 1>&3; cat f' hi 0
}

@test "a command prefix assignment reaches the child environment" {
  check 'X=1 env | grep ^X=' X=1 0
}

@test "a missing command gives 127 (POSIX XCU 2.8.2)" {
  check 'nosuchcmd-xyz 2>/dev/null; echo $?' 127 0
}

@test "a file without execute permission gives 126 (POSIX XCU 2.8.2)" {
  printf 'echo hi\n' >plain
  chmod 644 plain
  check './plain 2>/dev/null; echo $?' 126 0
}

@test "a text file without a shebang runs as a shell script (POSIX XCU 2.9.1.6)" {
  printf 'echo from-script\n' >noshebang
  chmod 755 noshebang
  # ksh93u+m 1.0.10 corrupts the heap on its ENOEXEC path: depending on the environment it runs the
  # file, aborts with "realloc(): invalid pointer", or segfaults, so for it only tinysh is asserted.
  local version
  version=$(lab_shell_version)
  case $version in
    *'93u+m/1.0.10'*)
      tiny './noshebang'
      expect 0 from-script
      ;;
    *) check './noshebang' from-script 0 ;;
  esac
}

@test "a failed redirection makes the command fail without running it" {
  ref 'cat 2>/dev/null <nosuchfile-xyz; echo $?'
  [ "$status" -eq 0 ]
  [ "$output" != 0 ]
  tiny 'cat 2>/dev/null <nosuchfile-xyz; echo $?'
  expect 0 1
}

@test "the shell pid stays the same inside a pipeline stage" {
  ref 'echo $$; echo $$ | cat'
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = "${lines[1]}" ]
  tiny 'echo $$; echo $$ | cat'
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = "${lines[1]}" ]
  [ "${lines[0]}" -gt 1 ]
}

@test "cd changes the shell itself, but not inside a pipeline stage" {
  local here
  here=$(pwd -P)
  check 'cd /; /bin/pwd -P' / 0
  check 'cd / | cat; /bin/pwd -P' "$here" 0
}

@test "a variable assignment is exported only in tinysh" {
  ref 'X=1; env | grep ^X='
  expect 1 ''
  tiny 'X=1; env | grep ^X='
  expect 0 X=1
}

@test "an assignment-only pipeline stage runs in a child, so it never reaches the shell" {
  # X=1 persists (no command name: it changes the shell); X=2 in a pipeline stage does not.
  tiny 'X=1; echo hi | X=2; echo "[$X]"'
  expect 0 '[1]'
}

@test "tinysh never field-splits an expansion; native zsh does not either" {
  local line='x="a b"; printf "[%s]" $x; echo'
  tiny "$line"
  expect 0 '[a b]'
  ref "$line"
  case $(lab_shell_family) in
    zsh) expect 0 '[a b]' ;;
    bash | zsh-sh | dash | busybox | posh | mksh | ksh93 | yash) expect 0 '[a][b]' ;;
    *) false ;;
  esac
}

@test "a builtin with a redirection leaves the shell's own descriptors intact" {
  tiny 'export A=1 >f; echo after; wc -c <f | tr -d " "'
  expect 0 $'after\n0'
}

@test "a redirection-only command creates the file and restores stdout" {
  tiny ': >g; echo still-here; wc -c <g | tr -d " "'
  expect 0 $'still-here\n0'
}

@test "a pipeline whose reader exits kills the writer with SIGPIPE (needs the parent to close its pipe ends)" {
  # The writer is finite but writes about 400 KB, more than a 64 KiB pipe holds, so a tinysh that
  # leaks a read end still blocks the writer and the test then fails only at BATS_TEST_TIMEOUT.
  tiny 'set -o pipefail; sh -c "i=0; while [ \$i -lt 200000 ]; do echo y; i=\$((i+1)); done" | head -n 1; echo $?'
  expect 0 $'y\n141'
}

@test "without pipefail the status is the last command's even if the writer was killed" {
  tiny 'sh -c "i=0; while [ \$i -lt 200000 ]; do echo y; i=\$((i+1)); done" | head -n 1; echo $?'
  expect 0 $'y\n0'
}

@test "a child killed by a signal reports 128 plus the signal number in tinysh" {
  tiny '/bin/sh -c "kill -KILL \$\$"; echo $?'
  expect 0 137
}

@test "an argument list too long is an exec failure with status 126" {
  # 65536 x 64 bytes = 4 MiB in one word: above ARG_MAX on macOS and MAX_ARG_STRLEN on Linux.
  awk 'BEGIN {
    s = "0123456789012345678901234567890123456789012345678901234567890123"
    printf "echo "
    for (i = 0; i < 65536; i++) printf "%s", s
    printf "\n"
  }' >big.sh
  run_lab_c 'exec "$@"' lab "$tinysh" big.sh
  [ "$status" -eq 126 ]
  [ "$output" = 'tinysh: echo: Argument list too long' ]
}

@test "the exit status of a signal death follows the shell family" {
  run_lab "$BATS_TEST_DIRNAME/probe.sh" sigstatus
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | posh | mksh) [ "$output" = 137 ] ;;
    ksh93) [ "$output" = 265 ] ;;
    yash) [ "$output" = 393 ] ;;
    *) false ;;
  esac
}

@test "whether the last stage of a pipeline runs in the current shell follows the shell family" {
  run_lab "$BATS_TEST_DIRNAME/probe.sh" lastpipe
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh | ksh93) [ "$output" = x ] ;;
    bash | zsh-sh | dash | busybox | posh | mksh | yash) [ "$output" = unset ] ;;
    *) false ;;
  esac
}

@test "a syntax error exits with 2 before any command on the line runs" {
  local line
  for line in 'echo a; | cat' 'echo "unterminated' 'echo a &&' 'echo a |' 'echo >' 'echo a &'; do
    tiny "$line"
    [ "$status" -eq 2 ]
    [ "${#lines[@]}" -eq 1 ]
    case $output in
      'tinysh: syntax error'*) ;;
      *) false ;;
    esac
  done
}

@test "a script file runs line by line and exit sets the status" {
  printf 'echo one\nexit 5\necho two\n' >s.sh
  run_lab_c 'exec "$@"' lab "$tinysh" s.sh
  expect 5 one
}

@test "standard input is read a byte at a time so a child can read the rest" {
  # tinysh must not read ahead: cat consumes the line after its own command.
  run_lab_c 'printf "%s\n" /bin/cat hello | "$1"' lab "$tinysh"
  expect 0 hello
}

@test "tinysh stops at an unsupported builtin option instead of guessing" {
  tiny 'set -e'
  expect 2 'tinysh: set: only -o pipefail and +o pipefail are supported'
}
