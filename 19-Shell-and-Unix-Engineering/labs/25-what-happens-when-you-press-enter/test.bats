#!/usr/bin/env bats
# What happens when you press Enter: the terminal line discipline, the shell's read-parse-expand-search-fork-exec-wait
# cycle, and the job-control hand-off of the terminal, probed with a pty and with enter-probe.sh.

setup_file() {
  export PTY_ENTER="$BATS_FILE_TMPDIR/pty-enter"
  "${CC:-cc}" -Wall -Wextra -Werror -O1 -o "$PTY_ENTER" "$BATS_TEST_DIRNAME/pty-enter.c"
}

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/enter-probe.sh"
}

# pty_shell INPUT SHELL-ARG...: run the shell under test on a new pty, typing INPUT into it.
pty_shell() {
  local input=$1
  shift
  lab_shell_words
  mkdir -p "$BATS_TEST_TMPDIR/home"
  run env HOME="$BATS_TEST_TMPDIR/home" ZDOTDIR="$BATS_TEST_TMPDIR/home" ENV=/dev/null \
    HISTFILE=/dev/null TERM=dumb PS1='ep> ' \
    "$PTY_ENTER" run "$input" "${LAB_SHELL_WORDS[@]}" "$@"
}

# interactive_flags: set INTERACTIVE to the options that start the shell under test as an interactive shell
# without reading the user's startup files.
interactive_flags() {
  case $(lab_shell_family) in
    bash) INTERACTIVE=(--norc --noprofile -i) ;;
    zsh | zsh-sh) INTERACTIVE=(-f -i) ;;
    dash | busybox | posh | mksh | ksh93 | yash) INTERACTIVE=(-i) ;;
    *) false ;;
  esac
}

# --- The terminal: what the kernel does with the Enter key before any shell sees it ---

@test "Enter is a CR on the wire; with ICRNL the line discipline turns it into NL and completes the line" {
  # shellcheck disable=SC2016 # expansion belongs to the shell under test
  run_lab_c 'exec "$0" line icrnl' "$PTY_ENTER"
  [ "$status" -eq 0 ]
  [ "$output" = 'readable_before_enter=0 readable_after_enter=1 bytes=3 data=ls\n echo=ls\r\n' ]
}

@test "without ICRNL a typed CR does not complete the line, but a bare NL does" {
  # shellcheck disable=SC2016 # expansion belongs to the shell under test
  run_lab_c 'exec "$0" line no-icrnl' "$PTY_ENTER"
  [ "$status" -eq 0 ]
  [ "$output" = 'readable_after_cr=0 readable_after_nl=1 bytes=4 data=ls\r\n' ]
}

@test "a canonical read(2) returns exactly one line even when two are queued and the buffer is large" {
  # shellcheck disable=SC2016 # expansion belongs to the shell under test
  run_lab_c 'exec "$0" line two-lines' "$PTY_ENTER"
  [ "$status" -eq 0 ]
  [ "$output" = 'first_bytes=2 first=a\n second_bytes=2 second=b\n' ]
}

@test "Ctrl-D delivers the partial line without a newline, and at the start of a line it is end of file" {
  # shellcheck disable=SC2016 # expansion belongs to the shell under test
  run_lab_c 'exec "$0" line eof' "$PTY_ENTER"
  [ "$status" -eq 0 ]
  [ "$output" = 'partial_bytes=1 partial=x then_bytes=0' ]
}

# --- The shell reads a line: nothing runs before Enter ---

@test "the read builtin blocks until Enter and then returns the line" {
  # shellcheck disable=SC2016 # expansion belongs to the shell under test
  pty_shell 'hi' -c 'read x; echo got:$x'
  [ "$status" -eq 0 ]
  [[ $output != *'got:'* ]]
  # shellcheck disable=SC2016 # expansion belongs to the shell under test
  pty_shell 'hi\r' -c 'read x; echo got:$x'
  [ "$status" -eq 0 ]
  [[ $output == *'got:hi\r\n'* ]]
}

@test "an interactive shell runs a line only after Enter and then exits on the typed exit" {
  interactive_flags
  # shellcheck disable=SC2016 # expansion belongs to the shell under test
  pty_shell 'echo $((6*7))\rexit\r' "${INTERACTIVE[@]}"
  [ "$status" -eq 0 ]
  [[ $output == *'42\r\n'* ]]
  [[ $output == *'status=exit:0'* ]]
}

@test "Enter inside an open quote does not run the command: the shell asks for another line" {
  interactive_flags
  pty_shell "echo 'one\\rtwo'\\rexit\\r" "${INTERACTIVE[@]}"
  [ "$status" -eq 0 ]
  [[ $output == *'one\r\ntwo\r\n'* ]]
}

# --- Fork, process groups, and the terminal hand-off ---

@test "an interactive shell puts a foreground command in its own process group and gives it the terminal" {
  interactive_flags
  pty_shell "'$PTY_ENTER' fgreport\\rexit\\r" "${INTERACTIVE[@]}"
  [ "$status" -eq 0 ]
  shell_pid=$(printf '%s\n' "$output" | sed -n 's/^child=//p')
  fg=$(printf '%s\n' "$output" | sed -n 's/.*fg: pid=\([0-9]*\) pgrp=\([0-9]*\) tpgrp=\([0-9-]*\).*/\1 \2 \3/p')
  [ -n "$shell_pid" ]
  [ -n "$fg" ]
  read -r cmd_pid cmd_pgrp cmd_tpgrp <<<"$fg"
  # The command is always in the foreground process group of the terminal.
  [ "$cmd_pgrp" -eq "$cmd_tpgrp" ]
  case $(lab_shell_family) in
    posh)
      # posh has no job control: the command stays in the shell's own group.
      [ "$cmd_pgrp" -eq "$shell_pid" ]
      ;;
    bash | zsh | zsh-sh | dash | busybox | mksh | ksh93 | yash)
      # Job control: the command leads a new group that is not the shell's.
      [ "$cmd_pgrp" -eq "$cmd_pid" ]
      [ "$cmd_pgrp" -ne "$shell_pid" ]
      ;;
    *) false ;;
  esac
}

@test "an external command runs in a child of the shell, not in the shell" {
  run_lab "$PROBE" fork "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = 'ppid_is_shell=yes pid_differs=yes' ]
}

# --- Exit status: not found, not executable, exit code, killed ---

@test "the status comes from the wait status of the child or from the search" {
  run_lab "$PROBE" status "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'exit_code=7'
  printf '%s\n' "$output" | grep -qx 'not_found=127'
  printf '%s\n' "$output" | grep -qx 'not_executable=126'
  # A child killed by SIGKILL (9): POSIX only says greater than 128; the number is the shell's choice.
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | mksh | posh) printf '%s\n' "$output" | grep -qx 'killed_by_sigkill=137' ;;
    ksh93) printf '%s\n' "$output" | grep -qx 'killed_by_sigkill=265' ;;
    yash) printf '%s\n' "$output" | grep -qx 'killed_by_sigkill=393' ;;
    *) false ;;
  esac
}

# --- Command search, ENOEXEC, shebang ---

@test "command search: PATH order, a PATH assignment forgets the remembered location, a function beats PATH, command skips it" {
  run_lab "$PROBE" search "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'first_path_entry=from-bin1'
  printf '%s\n' "$output" | grep -qx 'after_path_assignment=from-bin2'
  printf '%s\n' "$output" | grep -qx 'function_beats_path=from-function'
  printf '%s\n' "$output" | grep -qx 'command_skips_function=from-bin2'
}

@test "an executable file with no #! line is run by a shell: bash runs itself, dash and zsh run /bin/sh" {
  run_lab "$PROBE" enoexec "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'status=0'
  self=$(printf '%s\n' "$output" | sed -n 's/^self=//p')
  bin_sh=$(printf '%s\n' "$output" | sed -n 's/^bin_sh=//p')
  ran=$(printf '%s\n' "$output" | sed -n 's/^ran://p')
  case $(lab_shell_family) in
    bash)
      [ "$self" = bash ]
      [ "$ran" = bash ]
      ;;
    dash | zsh | zsh-sh)
      [ "$ran" = "$bin_sh" ]
      ;;
    busybox | mksh | ksh93 | yash | posh)
      # The standard requires the shell to run the file; which interpreter does so is not asserted here.
      printf '%s\n' "$output" | grep -q '^ran:'
      ;;
    *) false ;;
  esac
}

@test "a #! line is handled by the kernel: the interpreter gets the script path and the arguments" {
  run_lab "$PROBE" shebang "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = "$BATS_TEST_TMPDIR/shebang-script one two words
status=0" ]
}

# --- Order of processing: expansion, then redirection, then exec ---

@test "words are expanded before the redirection is opened, and a failed redirection means the command never runs" {
  run_lab "$PROBE" redirect "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -q 'expanded-first'
  printf '%s\n' "$output" | grep -qx 'redirect_status_nonzero=yes'
  printf '%s\n' "$output" | grep -qx 'command_ran=no'
}
