#!/usr/bin/env bats
# Facts the note "Debugging Bash with lldb" relies on that hold without a debugger:
# which process runs each construct (what to attach to), and the script-level hooks that mirror bash's C state.

setup() {
  load ../lib/lab
  PIDS="$BATS_TEST_DIRNAME/pids.sh"
  HOOKS="$BATS_TEST_DIRNAME/hooks.sh"
  FAMILY=$(lab_shell_family)
}

# teardown: a gate subshell that a failed test left stopped must not outlive the test (SIGKILL works on a stopped process).
teardown() {
  if [ -s "$BATS_TEST_TMPDIR/gate.pid" ]; then
    kill -KILL "$(<"$BATS_TEST_TMPDIR/gate.pid")" 2>/dev/null || true
  fi
  if [ -n "${script_pid-}" ]; then
    kill -KILL "$script_pid" 2>/dev/null || true
  fi
}

# field NAME: print the value pids.sh or hooks.sh reported on the line that starts with NAME.
field() {
  local line
  while IFS= read -r line; do
    case $line in
      "$1 "*)
        printf '%s\n' "${line#"$1 "}"
        return 0
        ;;
      *) ;;
    esac
  done <<<"$output"
  return 1
}

# read_pids: set one variable per line of pids.sh output.
read_pids() {
  parent=$(field parent)
  dollar_sub=$(field dollar-in-subshell)
  subshell=$(field subshell)
  comsub=$(field comsub)
  pipe_first=$(field pipe-first)
  pipe_last=$(field pipe-last)
  async_pid=$(field async)
}

# bash_before_xtracefd: succeed when the bash under test predates BASH_XTRACEFD (bash-4.1, CHANGES).
bash_before_xtracefd() {
  case $(lab_shell_version) in
    3.* | 4.0.*) return 0 ;;
    *) return 1 ;;
  esac
}

# bash_before_bashpid: succeed when the bash under test predates BASHPID (bash-4.0, CHANGES).
bash_before_bashpid() {
  case $(lab_shell_version) in
    3.*) return 0 ;;
    *) return 1 ;;
  esac
}

@test "pids.sh: seven lines, each a name and a numeric PID" {
  run_lab "$PIDS"
  [ "$status" -eq 0 ]
  count=0
  while IFS= read -r _; do count=$((count + 1)); done <<<"$output"
  [ "$count" -eq 7 ]
  for name in parent dollar-in-subshell subshell comsub pipe-first pipe-last async; do
    value=$(field "$name")
    case $value in
      '' | *[!0-9]*) false ;;
      *) ;;
    esac
  done
}

@test "\$\$ is unchanged inside a subshell (POSIX.1-2024 XCU 2.5.2), so it is the wrong PID to attach to" {
  run_lab "$PIDS"
  [ "$status" -eq 0 ]
  read_pids
  [ "$dollar_sub" = "$parent" ]
}

@test "a ( ) subshell body runs in its own process, except in ksh93's virtual subshell" {
  run_lab "$PIDS"
  [ "$status" -eq 0 ]
  read_pids
  case $FAMILY in
    ksh93) [ "$subshell" = "$parent" ] ;;
    bash | zsh | zsh-sh | dash | mksh | yash | posh | busybox) [ "$subshell" != "$parent" ] ;;
    *) false ;;
  esac
}

@test "a command substitution runs in its own process, except in ksh93" {
  run_lab "$PIDS"
  [ "$status" -eq 0 ]
  read_pids
  case $FAMILY in
    ksh93) [ "$comsub" = "$parent" ] ;;
    bash | zsh | zsh-sh | dash | mksh | yash | posh | busybox) [ "$comsub" != "$parent" ] ;;
    *) false ;;
  esac
}

@test "an asynchronous list and the first pipeline stage always fork, into different processes" {
  run_lab "$PIDS"
  [ "$status" -eq 0 ]
  read_pids
  [ "$async_pid" != "$parent" ]
  [ "$pipe_first" != "$parent" ]
  [ "$async_pid" != "$pipe_first" ]
}

@test "the last pipeline stage runs in the current shell only in ksh93 and native zsh" {
  run_lab "$PIDS"
  [ "$status" -eq 0 ]
  read_pids
  case $FAMILY in
    ksh93 | zsh) [ "$pipe_last" = "$parent" ] ;;
    bash | zsh-sh | dash | mksh | yash | posh | busybox) [ "$pipe_last" != "$parent" ] ;;
    *) false ;;
  esac
}

@test "BASH_COMMAND is the command re-printed from the parse tree, not the source text" {
  run_lab "$HOOKS" command
  [ "$status" -eq 0 ]
  case $FAMILY in
    bash)
      # The eval word keeps its quoting and blanks; the command it runs is printed normalized.
      [ "$output" = "cmd=<eval 'echo   a    b  # a comment'>
cmd=<echo a b>
a b" ]
      ;;
    zsh | zsh-sh | dash | ksh93 | mksh | yash | posh | busybox) [ "$output" = "BASH_COMMAND=unset" ] ;;
    *) false ;;
  esac
}

@test "under extdebug a DEBUG trap that fails skips the command; without it the command runs" {
  case $FAMILY in
    bash)
      run_lab "$HOOKS" extdebug
      [ "$status" -eq 0 ]
      [ "$output" = "ran" ]
      run_lab "$HOOKS" noskip
      [ "$status" -eq 0 ]
      [ "$output" = "skipped
ran" ]
      ;;
    zsh | zsh-sh | dash | ksh93 | mksh | yash | posh | busybox)
      run_lab_c 'shopt -s extdebug'
      [ "$status" -ne 0 ]
      ;;
    *) false ;;
  esac
}

@test "BASH_XTRACEFD moves the xtrace stream in bash 4.1 and later and BusyBox ash, and is ignored elsewhere" {
  trace="$BATS_TEST_TMPDIR/trace"
  run_lab "$HOOKS" xtracefd "$trace"
  [ "$status" -eq 0 ]
  case $FAMILY in
    bash)
      if bash_before_xtracefd; then
        case $output in
          *"T echo traced"*) ;;
          *) false ;;
        esac
        [ ! -s "$trace" ]
      else
        [ "$output" = traced ]
        grep -q '^T echo traced$' "$trace"
      fi
      ;;
    busybox)
      # BusyBox ash honors the variable too (measured: 1.37.0 in the Alpine and Debian images).
      [ "$output" = traced ]
      grep -q '^T echo traced$' "$trace"
      ;;
    zsh | zsh-sh | dash | ksh93 | mksh | yash | posh)
      case $output in
        *"T echo traced"*) ;;
        *) false ;;
      esac
      [ ! -s "$trace" ]
      ;;
    *) false ;;
  esac
}

@test "BASHPID, where it exists, is the real PID of the subshell and differs from \$\$" {
  run_lab "$HOOKS" bashpid
  [ "$status" -eq 0 ]
  real=$(field real)
  dollar=$(field dollar)
  bashpid=$(field bashpid)
  case $FAMILY in
    bash)
      if bash_before_bashpid; then
        [ "$bashpid" = unset ]
      else
        [ "$bashpid" = "$real" ]
        [ "$bashpid" != "$dollar" ]
      fi
      ;;
    zsh | zsh-sh | dash | ksh93 | mksh | yash | posh | busybox)
      # Not a bash feature: either unset, or (if a shell defines it) still the real PID.
      [ "$bashpid" = unset ] || [ "$bashpid" = "$real" ]
      ;;
    *) false ;;
  esac
}

@test "a subshell can stop itself by \$BASHPID so a debugger can attach, then resume with SIGCONT" {
  prefix="$BATS_TEST_TMPDIR/gate"
  case $FAMILY in
    bash)
      if bash_before_bashpid; then
        # shellcheck disable=SC2016 # the expansion belongs to the shell under test
        run_lab_c 'echo "${BASHPID-unset}"'
        [ "$output" = unset ]
        return 0
      fi
      lab_shell_words
      "${LAB_SHELL_WORDS[@]}" "$HOOKS" gate "$prefix" </dev/null &
      script_pid=$!
      lab_poll 5 test -s "$prefix.pid"
      gate_pid=$(<"$prefix.pid")
      # The subshell has announced itself; after a full second it must still be stopped, not finished.
      sleep 1
      [ ! -e "$prefix.resumed" ]
      kill -0 "$gate_pid"
      kill -CONT "$gate_pid"
      lab_poll 5 test -e "$prefix.resumed"
      wait "$script_pid"
      ;;
    zsh | zsh-sh | dash | ksh93 | mksh | yash | posh | busybox)
      # No $BASHPID, so this gate cannot be built the same way: the probe must not claim to be bash.
      # shellcheck disable=SC2016 # the expansion belongs to the shell under test
      run_lab_c '[ -z "${BASH_VERSION-}" ]'
      [ "$status" -eq 0 ]
      ;;
    *) false ;;
  esac
}

@test "LINENO counts script lines in every shell that sets it; Debian's dash leaves it unset" {
  # shellcheck disable=SC2016 # the dollar sign is part of the literal grep pattern
  first=$(grep -n 'echo "first \$LINENO"' "$HOOKS")
  first=${first%%:*}
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'echo "${LINENO+set}"'
  lineno_set=$output
  run_lab "$HOOKS" lineno
  [ "$status" -eq 0 ]
  got_first=$(field first)
  got_second=$(field second)
  if [ "$lineno_set" = set ]; then
    [ "$got_first" = "$first" ]
    [ "$got_second" = "$((first + 1))" ]
  else
    # Only Debian's dash package (0.5.12-12) lacks LINENO; upstream dash (Alpine 0.5.12, Homebrew 0.5.13) has it.
    [ "$FAMILY" = dash ]
    [ -z "$got_first" ]
    [ -z "$got_second" ]
  fi
}

@test "hooks.sh rejects an unknown mode with status 2" {
  run_lab "$HOOKS" no-such-mode
  [ "$status" -eq 2 ]
}
