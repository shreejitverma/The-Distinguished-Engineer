#!/usr/bin/env bats
# Tests for the shell cost model lab: process-creation cost, where the forks sit, and pipe crossings.
# Measured lines are echoed to fd 3 so `bats --tap` shows the numbers the note quotes.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/cost_probe.sh"
  export TMPDIR="$BATS_TEST_TMPDIR"
}

# build_harness: compile the C harness into the test's scratch directory and set H to its path.
build_harness() {
  run_lab "$PROBE" build "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  H=$output
  [ -x "$H" ]
}

# emit LINE: show a measured line in the TAP stream.
emit() {
  echo "# $1" >&3
}

# expect_kv LINE KEY VALUE: the value of KEY in LINE is exactly VALUE.
expect_kv() {
  local got
  got=$(kv "$1" "$2") || return 1
  [ "$got" = "$3" ]
}

# kv LINE KEY: print the value of KEY in a line of key=value words.
kv() {
  local word
  for word in $1; do
    case $word in
      "$2="*)
        printf '%s\n' "${word#*=}"
        return 0
        ;;
      *) ;;
    esac
  done
  return 1
}

# loop_cost KIND N: print the per-iteration microseconds of a loop of KIND under the shell under test.
loop_cost() {
  run_lab "$PROBE" loop "$1" "$2" "$H"
  [ "$status" -eq 0 ]
  emit "$output"
  kv "$output" per_iter_us
}

# at_least A FACTOR B: succeed when A >= FACTOR * B (decimal arithmetic in awk).
at_least() {
  awk -v a="$1" -v f="$2" -v b="$3" 'BEGIN { exit !(a >= f * b) }'
}

# at_most A FACTOR B: succeed when A <= FACTOR * B.
at_most() {
  awk -v a="$1" -v f="$2" -v b="$3" 'BEGIN { exit !(a <= f * b) }'
}

# spawn_cost MODE N MIB: print per_op_us of the C harness creating N children with MIB of parent memory.
spawn_cost() {
  run "$H" spawn "$1" "$2" "$3"
  [ "$status" -eq 0 ]
  emit "$output"
  kv "$output" per_op_us
}

# expect_where CONSTRUCT EXPECTED: the external command run by CONSTRUCT is a direct child (direct) or not (nested).
expect_where() {
  run_lab "$PROBE" where "$1"
  [ "$status" -eq 0 ]
  [ "$output" = "$2" ]
}

# bash_before_4_2: succeed when the shell under test is a bash older than 4.2 (no shopt lastpipe).
bash_before_4_2() {
  case $(lab_shell_version) in
    [1-3].* | 4.[01].*) return 0 ;;
    *) return 1 ;;
  esac
}

# bash_before_5_1: succeed when the shell under test is a bash older than 5.1 (NEWS: fork optimization).
bash_before_5_1() {
  case $(lab_shell_version) in
    [1-4].* | 5.0.*) return 0 ;;
    *) return 1 ;;
  esac
}

@test "harness: nop exits 0, now prints a bounded integer, an unknown mode is rejected" {
  build_harness
  run "$H" nop
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run "$H" now
  [ "$status" -eq 0 ]
  [[ $output =~ ^[0-9]+$ ]]
  [ "$output" -lt 1000000000 ]
  run "$H" spawn bogus 1 0
  [ "$status" -eq 2 ]
  run "$H" frobnicate
  [ "$status" -eq 2 ]
}

@test "probe: an unknown mode, kind, or construct is rejected" {
  run_lab "$PROBE" frobnicate
  [ "$status" -eq 2 ]
  run_lab "$PROBE" where no-such-construct
  [ "$status" -eq 2 ]
  build_harness
  run_lab "$PROBE" loop no-such-kind 1 "$H"
  [ "$status" -eq 2 ]
}

@test "an external command costs at least 20 times a builtin in a loop" {
  build_harness
  builtin=$(loop_cost builtin 2000)
  external=$(loop_cost external 200)
  at_least "$external" 20 "$builtin"
}

@test "a shell function call is cheap: the empty loop is the floor, a call stays within 30 builtins, far below an external" {
  build_harness
  empty=$(loop_cost empty 2000)
  builtin=$(loop_cost builtin 2000)
  function_call=$(loop_cost function 2000)
  external=$(loop_cost external 200)
  at_most "$empty" 1.5 "$builtin"
  at_most "$function_call" 30 "$builtin"
  at_most "$function_call" 0.1 "$external"
}

@test "fork without exec: subshell and command substitution of a builtin cost a fork (virtual in ksh93)" {
  build_harness
  builtin=$(loop_cost builtin 2000)
  subshell=$(loop_cost subshell 300)
  comsub=$(loop_cost comsub-builtin 300)
  external=$(loop_cost external 200)
  case $(lab_shell_family) in
    ksh93)
      # ksh93 runs a subshell or a builtin command substitution inside the same process.
      at_most "$subshell" 1 150
      at_most "$comsub" 1 150
      ;;
    bash | zsh | zsh-sh | dash | yash | busybox | posh | mksh)
      at_least "$subshell" 10 "$builtin"
      at_least "$comsub" 10 "$builtin"
      # Forking and exiting is cheaper than forking and exec'ing a program.
      at_least "$external" 1.5 "$subshell"
      at_least "$external" 1.5 "$comsub"
      ;;
    *) false ;;
  esac
}

@test "a two-stage pipeline of builtins costs at least 10 builtins: every stage is a process" {
  build_harness
  builtin=$(loop_cost builtin 2000)
  pipeline=$(loop_cost pipeline 300)
  at_least "$pipeline" 10 "$builtin"
}

@test "command substitution of an external command costs about one external, not two" {
  build_harness
  external=$(loop_cost external 200)
  comsub_external=$(loop_cost comsub-external 200)
  at_least "$comsub_external" 0.5 "$external"
  at_most "$comsub_external" 3 "$external"
}

@test "model check: the shell loop cost of an external is within 0.5x-3x of raw fork+exec from C" {
  build_harness
  raw=$(spawn_cost forkexec 100 0)
  shell=$(loop_cost external 200)
  at_least "$shell" 0.5 "$raw"
  at_most "$shell" 3 "$raw"
}

@test "exec is the expensive half: fork+exec costs at least 1.5 times fork alone" {
  build_harness
  fork_only=$(spawn_cost fork 100 0)
  fork_exec=$(spawn_cost forkexec 100 0)
  at_least "$fork_exec" 1.5 "$fork_only"
}

@test "every process-creation primitive runs: fork, fork+exec, vfork+exec, posix_spawn" {
  build_harness
  for mode in fork forkexec vforkexec spawn; do
    run "$H" spawn "$mode" 20 0
    [ "$status" -eq 0 ]
    emit "$output"
    expect_kv "$output" mode "$mode"
    expect_kv "$output" n 20
  done
}

@test "parent size: fork cost tracks resident memory on Linux, not on macOS; posix_spawn is flat on both" {
  build_harness
  small=$(spawn_cost fork 50 0)
  large=$(spawn_cost fork 50 256)
  spawn_small=$(spawn_cost spawn 50 0)
  spawn_large=$(spawn_cost spawn 50 256)
  case $(uname -s) in
    Linux)
      # fork(2): the cost is duplicating the parent's page tables.
      at_least "$large" 1.5 "$small"
      ;;
    Darwin)
      # XNU copies the map lazily: fork cost does not follow resident pages.
      at_most "$large" 2 "$small"
      ;;
    *) false ;;
  esac
  at_most "$spawn_large" 2 "$spawn_small"
}

@test "pipe crossings: the cost is per write call first and per byte second" {
  build_harness
  total=262144
  run "$H" pipe 1 "$total"
  [ "$status" -eq 0 ]
  emit "$output"
  expect_kv "$output" writes 262144
  slow=$(kv "$output" mb_per_s)
  run "$H" pipe 4096 "$total"
  [ "$status" -eq 0 ]
  emit "$output"
  expect_kv "$output" writes 64
  run "$H" pipe 65536 "$total"
  [ "$status" -eq 0 ]
  emit "$output"
  expect_kv "$output" writes 4
  fast=$(kv "$output" mb_per_s)
  at_least "$fast" 10 "$slow"
}

@test "where the forks sit: a plain command, a pipeline stage, a two-command subshell, and a subshell with its own EXIT trap" {
  expect_where plain direct
  expect_where pipeline-stage direct
  case $(lab_shell_family) in
    ksh93)
      # A virtual subshell never forks, so the shell itself forks tick: a direct child.
      expect_where subshell-two direct
      expect_where comsub-two direct
      ;;
    bash | zsh | zsh-sh | dash | yash | busybox | posh | mksh)
      # The subshell must outlive tick to run the second command, so tick is a grandchild.
      expect_where subshell-two nested
      expect_where comsub-two nested
      ;;
    *) false ;;
  esac
  # An EXIT trap set inside the subshell must run after the command, so the subshell cannot exec it.
  expect_where subshell-trap nested
  expect_where comsub-trap nested
}

@test "where the forks sit: the last command of a subshell is exec'd in place" {
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | yash | busybox | posh | mksh | ksh93)
      expect_where subshell-last direct
      ;;
    *) false ;;
  esac
}

@test "where the forks sit: command substitution of one external (bash 5.1 added the optimization)" {
  case $(lab_shell_family) in
    bash)
      if bash_before_5_1; then
        expect_where comsub-last nested
      else
        expect_where comsub-last direct
      fi
      ;;
    zsh | zsh-sh | dash | yash | busybox | posh | mksh | ksh93)
      expect_where comsub-last direct
      ;;
    *) false ;;
  esac
}

@test "where the forks sit: a brace group as a pipeline stage" {
  case $(lab_shell_family) in
    bash | mksh | posh)
      expect_where group-stage nested
      ;;
    zsh | zsh-sh | dash | yash | busybox | ksh93)
      expect_where group-stage direct
      ;;
    *) false ;;
  esac
}

@test "the last pipeline stage runs in the current shell only in native zsh and ksh93 (bash with lastpipe)" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'echo x | read -r v; echo "${v-unset}"'
  [ "$status" -eq 0 ]
  family=$(lab_shell_family)
  case $family in
    zsh | ksh93) [ "$output" = x ] ;;
    bash | zsh-sh | dash | yash | busybox | posh | mksh) [ "$output" = unset ] ;;
    *) false ;;
  esac
  if [ "$family" = bash ]; then
    # shellcheck disable=SC2016 # the expansion belongs to the shell under test
    run_lab_c 'shopt -s lastpipe; echo x | read -r v; echo "${v-unset}"'
    if bash_before_4_2; then
      case $output in
        *"invalid shell option name"*) ;;
        *) false ;;
      esac
    else
      [ "$status" -eq 0 ]
      [ "$output" = x ]
    fi
  fi
}
