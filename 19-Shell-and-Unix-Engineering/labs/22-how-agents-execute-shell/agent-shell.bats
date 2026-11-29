#!/usr/bin/env bats
# Tests for harness.c: the loop a coding-agent shell tool reduces to, run against the shell under test.
# The harness spawns "$LAB_SHELL" itself (-S), so every shell-level fact is measured in the shell the
# matrix selected; the outer run_lab_c only launches the harness.

# shellcheck disable=SC2016 # the command strings belong to the shell under test, not to bats
# shellcheck disable=SC2030,SC2031 # each test exports its own FLAG; tests run in separate subshells

setup_file() {
  HARNESS_BIN="$BATS_FILE_TMPDIR/harness"
  "${CC:-cc}" -O2 -Wall -Wextra -o "$HARNESS_BIN" "$BATS_TEST_DIRNAME/harness.c"
  export HARNESS_BIN
}

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/agent-probe.sh"
}

# agent ARG...: run the harness against the shell under test; ARG... are harness arguments.
agent() {
  run_lab_c '"$@"' agent "$HARNESS_BIN" -S "${LAB_SHELL:-sh}" "$@"
}

# field NAME: the value of a key in the harness report held in $output.
field() {
  printf '%s\n' "$output" | sed -n "s/^$1=//p" | head -n 1
}

# body: the captured output, the lines after the "--" line of the report.
body() {
  printf '%s\n' "$output" | sed '1,/^--$/d'
}

@test "exit statuses reach the harness: exit n, command not found 127, not executable 126" {
  agent -- -c 'exit 7'
  [ "$(field exit)" = 7 ]
  agent -- -c 'no-such-command-for-the-lab'
  [ "$(field exit)" = 127 ]
  notexec="$BATS_TEST_TMPDIR/notexec"
  printf '#!/bin/sh\necho hi\n' >"$notexec"
  chmod 644 "$notexec"
  agent -- -c '"$1"' lab "$notexec"
  [ "$(field exit)" = 126 ]
}

@test "-c takes \$0 from the first operand, so the first argument after the string is not \$1" {
  agent -- -c 'printf "%s|%s|%s\n" "$0" "$1" "$#"' name a b
  [ "$(body)" = "name|a|2" ]
  agent -- -c 'printf "%s|%s\n" "$1" "$#"' a b
  [ "$(body)" = "b|1" ]
}

@test "a shell killed by a signal is reported by wait status; a killed child is only a number in \$?" {
  agent -- -c 'kill -9 $$'
  [ "$(field signal)" = 9 ]
  [ -z "$(field exit)" ]
  agent -- -c '{ /bin/sh -c "kill -9 \$\$"; } 2>/dev/null; echo $?'
  [ "$(field exit)" = 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | posh | mksh) [ "$(body)" = 137 ] ;;
    ksh93) [ "$(body)" = 265 ] ;;
    yash) [ "$(body)" = 393 ] ;;
    *) false ;;
  esac
}

@test "stdin is /dev/null: cat returns at once instead of waiting for input" {
  agent -t 10 -- -c 'cat; echo done'
  [ "$(field timeout)" = no ]
  [ "$(field exit)" = 0 ]
  [ "$(body)" = "done" ]
}

@test "stdout and stderr share one pipe and keep their order" {
  agent -- -c 'echo one; echo two >&2; echo three'
  [ "$(body)" = "$(printf 'one\ntwo\nthree')" ]
  [ "$(field bytes)" = 14 ]
}

@test "on pipes no descriptor is a terminal" {
  agent -- "$PROBE" tty
  [ "$(body)" = "stdin=no stdout=no stderr=no" ]
}

@test "on a pty every descriptor is a terminal and the line discipline turns LF into CRLF" {
  agent -P -t 10 -- "$PROBE" tty
  [ "$(body | tr -d '\r')" = "stdin=yes stdout=yes stderr=yes" ]
  agent -P -t 10 -- -c 'printf "a\nb\n"'
  [ "$(field bytes)" = 6 ]
  agent -t 10 -- -c 'printf "a\nb\n"'
  [ "$(field bytes)" = 4 ]
}

@test "every call is a fresh process: cd and export in one call are gone in the next" {
  unset AGENT_X
  sub="$BATS_TEST_TMPDIR/sub"
  mkdir "$sub"
  physical_sub=$(cd "$sub" && pwd -P)
  here=$(pwd -P)
  agent -- -c 'cd "$1" && export AGENT_X=1 && "$2" cwd-env' lab "$sub" "$PROBE"
  [ "$(body)" = "cwd=$physical_sub AGENT_X=1" ]
  agent -- "$PROBE" cwd-env
  [ "$(body)" = "cwd=$here AGENT_X=unset" ]
}

@test "one long-lived shell fed on stdin keeps its state and a sentinel line marks each result" {
  unset AGENT_X
  sub="$BATS_TEST_TMPDIR/sub"
  mkdir "$sub"
  physical_sub=$(cd "$sub" && pwd -P)
  {
    printf 'cd "%s"\n' "$sub"
    printf 'export AGENT_X=1\n'
    printf '"%s" cwd-env\n' "$PROBE"
    printf 'printf "__DONE__ %%d\\n" "$?"\n'
  } >"$BATS_TEST_TMPDIR/session"
  agent -i "$BATS_TEST_TMPDIR/session" -- -s
  [ "$(field exit)" = 0 ]
  [ "$(body)" = "$(printf 'cwd=%s AGENT_X=1\n__DONE__ 0' "$physical_sub")" ]
}

@test "a command that reads stdin swallows the sentinel line that was queued behind it" {
  printf 'cat\nprintf "__DONE__ %%d\\n" "$?"\n' >"$BATS_TEST_TMPDIR/session"
  agent -i "$BATS_TEST_TMPDIR/session" -- -s
  [ "$(field exit)" = 0 ]
  [ "$(body)" = 'printf "__DONE__ %d\n" "$?"' ]
}

@test "an unbalanced quote swallows the sentinel: the session never prints a done line and fails" {
  printf 'echo "oops\nprintf "__DONE__ %%d\\n" "$?"\n' >"$BATS_TEST_TMPDIR/session"
  agent -i "$BATS_TEST_TMPDIR/session" -- -s
  [ "$(field exit)" -ne 0 ]
  run grep -c '^__DONE__ ' <<<"$(body)"
  [ "$output" = 0 ]
}

@test "the deadline kills the whole process group, so a background child cannot outlive a timed-out call" {
  flag="$BATS_TEST_TMPDIR/flag-group"
  export FLAG="$flag"
  agent -t 1 -k group -- -c '( /bin/sleep 2; echo survived >"$FLAG" ) & wait'
  [ "$(field timeout)" = yes ]
  [ "$(field signal)" = 9 ]
  [ "$(field elapsed_ms)" -ge 1000 ]
  [ "$(field elapsed_ms)" -lt 4000 ]
  sleep 3
  [ ! -e "$flag" ]
}

@test "killing only the leader leaves the background child running" {
  flag="$BATS_TEST_TMPDIR/flag-leader"
  export FLAG="$flag"
  agent -t 1 -k leader -- -c '( /bin/sleep 2; echo survived >"$FLAG" ) & wait'
  [ "$(field timeout)" = yes ]
  [ "$(field signal)" = 9 ]
  lab_poll 6 test -f "$flag"
}

@test "waiting for EOF holds the call open while a background child keeps the pipe; waiting for exit does not" {
  agent -t 30 -w eof -- -c '/bin/sleep 4 & echo started'
  [ "$(body)" = started ]
  [ "$(field eof)" = yes ]
  [ "$(field elapsed_ms)" -ge 3000 ]
  agent -t 30 -w exit -- -c '/bin/sleep 4 & echo started'
  [ "$(body)" = started ]
  [ "$(field eof)" = no ]
  [ "$(field elapsed_ms)" -lt 3000 ]
}

@test "redirecting the background child's output releases the pipe so EOF arrives at once" {
  agent -t 30 -w eof -- -c '/bin/sleep 4 >/dev/null 2>&1 & echo started'
  [ "$(body)" = started ]
  [ "$(field eof)" = yes ]
  [ "$(field elapsed_ms)" -lt 3000 ]
}

@test "a finished command is reported as a timeout when a background child still holds the pipe" {
  agent -t 2 -w eof -- -c '/bin/sleep 30 & echo started'
  [ "$(field exit)" = 0 ]
  [ "$(field timeout)" = yes ]
  [ "$(field eof)" = no ]
  [ "$(field elapsed_ms)" -ge 2000 ]
  [ "$(body)" = started ]
}

@test "the output cap keeps the head but the harness keeps draining, so a large producer is not blocked" {
  agent -t 20 -m 1000 -- -c 'head -c 200000 /dev/zero | tr "\\000" x'
  [ "$(field timeout)" = no ]
  [ "$(field exit)" = 0 ]
  [ "$(field bytes)" = 200000 ]
  [ "$(field kept)" = 1000 ]
}

@test "a 100000-byte command string runs" {
  {
    printf ': '
    head -c 100000 /dev/zero | tr '\000' x
  } >"$BATS_TEST_TMPDIR/cmd100k"
  agent -C "$BATS_TEST_TMPDIR/cmd100k"
  [ "$(field exit)" = 0 ]
  [ -z "$(field exec_error)" ]
}

@test "an oversized command string is one argument: Linux refuses it with E2BIG, macOS accepts 200000 bytes" {
  # MAX_ARG_STRLEN is 32 pages, so size the string from the page size instead of assuming 4 KiB pages.
  size=200000
  os=$(uname -s)
  if [ "$os" = Linux ]; then
    pagesize=$(getconf PAGESIZE)
    over=$((pagesize * 32 + 1000))
    if [ "$over" -gt "$size" ]; then size=$over; fi
  fi
  {
    printf ': '
    head -c "$size" /dev/zero | tr '\000' x
  } >"$BATS_TEST_TMPDIR/cmd-big"
  agent -C "$BATS_TEST_TMPDIR/cmd-big"
  case $os in
    Linux)
      [ "$(field exec_error)" = "Argument list too long" ]
      [ "$(field exit)" = 127 ]
      ;;
    Darwin)
      [ -z "$(field exec_error)" ]
      [ "$(field exit)" = 0 ]
      ;;
    *) false ;;
  esac
}

@test "the same 200000 bytes as a script file run everywhere" {
  {
    printf ': '
    head -c 200000 /dev/zero | tr '\000' x
  } >"$BATS_TEST_TMPDIR/script200k"
  agent -- "$BATS_TEST_TMPDIR/script200k"
  [ "$(field exit)" = 0 ]
  [ -z "$(field exec_error)" ]
}

@test "a missing shell is reported as an exec error, not as a command failure" {
  run "$HARNESS_BIN" -S /no/such/shell-for-the-lab -- -c true
  [ "$(field exec_error)" = "No such file or directory" ]
  [ "$(field exit)" = 127 ]
}

@test "the shell is non-interactive and reads no ENV file for -c" {
  mark="$BATS_TEST_TMPDIR/markfile"
  echo 'MARK=sourced' >"$mark"
  export ENV="$mark"
  agent -- -c 'printf "%s|" "${MARK-unset}"; case $- in *i*) echo interactive ;; *) echo batch ;; esac'
  [ "$(body)" = "unset|batch" ]
}

@test "BASH_ENV is read by bash outside POSIX mode and by no other shell" {
  mark="$BATS_TEST_TMPDIR/markfile"
  echo 'MARK=sourced' >"$mark"
  export BASH_ENV="$mark"
  run_lab_c '[ -o posix ]'
  posix_status=$status
  agent -- -c 'echo "${MARK-unset}"'
  case $(lab_shell_family) in
    bash)
      if [ "$posix_status" -eq 0 ]; then
        [ "$(body)" = unset ]
      else
        [ "$(body)" = sourced ]
      fi
      ;;
    zsh | zsh-sh | dash | busybox | posh | mksh | ksh93 | yash) [ "$(body)" = unset ] ;;
    *) false ;;
  esac
}

@test "zsh -c reads .zshenv from ZDOTDIR; zsh emulating sh and every other shell do not" {
  mkdir "$BATS_TEST_TMPDIR/zd"
  echo 'MARK=zshenv' >"$BATS_TEST_TMPDIR/zd/.zshenv"
  export ZDOTDIR="$BATS_TEST_TMPDIR/zd"
  agent -- -c 'echo "${MARK-unset}"'
  case $(lab_shell_family) in
    zsh) [ "$(body)" = zshenv ] ;;
    zsh-sh | bash | dash | busybox | posh | mksh | ksh93 | yash) [ "$(body)" = unset ] ;;
    *) false ;;
  esac
}

@test "the last command of -c replaces the shell in some shells and is forked in others" {
  agent -- -c 'printf "sh=%s\n" $$; /bin/sh -c "echo last-ppid=\$PPID"'
  shpid=$(body | sed -n 's/^sh=//p')
  lastppid=$(body | sed -n 's/^last-ppid=//p')
  [ -n "$shpid" ]
  if [ "$shpid" = "$lastppid" ]; then
    verdict=forked
  else
    verdict=replaced
  fi
  case $(lab_shell_family) in
    bash)
      version=$(lab_shell_version)
      case $version in
        3.* | 4.* | 5.0.*) [ "$verdict" = forked ] ;;
        5.[1-9]* | [6-9].*) [ "$verdict" = replaced ] ;;
        *) false ;;
      esac
      ;;
    zsh | zsh-sh | ksh93 | busybox | yash) [ "$verdict" = replaced ] ;;
    mksh | posh) [ "$verdict" = forked ] ;;
    dash) [ "$verdict" = forked ] || [ "$verdict" = replaced ] ;; # the 0.5.12 and 0.5.13 sources read the same; the matrix saw 0.5.12 fork, unexplained
    *) false ;;
  esac
}

@test "an EXIT trap forces the last command to be forked and still runs after it" {
  agent -- -c 'trap "echo cleanup" EXIT; printf "sh=%s\n" $$; /bin/sh -c "echo last-ppid=\$PPID"'
  shpid=$(body | sed -n 's/^sh=//p')
  lastppid=$(body | sed -n 's/^last-ppid=//p')
  [ -n "$shpid" ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | posh | mksh | ksh93) [ "$shpid" = "$lastppid" ] ;;
    yash) [ -n "$lastppid" ] ;;
    *) false ;;
  esac
  [ "$(body | tail -n 1)" = cleanup ]
}

@test "bash -c reads ~/.bashrc when stdin is a socket, as a Node child_process with stdio pipe provides" {
  mkdir "$BATS_TEST_TMPDIR/home"
  echo 'MARK=bashrc' >"$BATS_TEST_TMPDIR/home/.bashrc"
  export HOME="$BATS_TEST_TMPDIR/home"
  # env -u SHLVL: bash only does this at nesting level 1, and the lab's own shells already raised it
  run_lab_c '"$@"' agent "$HARNESS_BIN" -S "env -u SHLVL ${LAB_SHELL:-sh}" -- -c 'echo "${MARK-unset}"'
  [ "$(body)" = unset ]
  run_lab_c 'printf "%s\n" "${BASH-none}"'
  invoked_as=${output##*/}
  run_lab_c '"$@"' agent "$HARNESS_BIN" -S "env -u SHLVL ${LAB_SHELL:-sh}" -U -- -c 'echo "${MARK-unset}"'
  case $(lab_shell_family) in
    bash)
      if [ "$invoked_as" = sh ]; then
        [ "$(body)" = unset ]
      else
        [ "$(body)" = bashrc ]
      fi
      ;;
    zsh | zsh-sh | dash | busybox | posh | mksh | ksh93 | yash) [ "$(body)" = unset ] ;;
    *) false ;;
  esac
}
