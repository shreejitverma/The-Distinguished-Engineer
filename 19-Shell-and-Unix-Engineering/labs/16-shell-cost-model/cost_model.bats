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

# number X: succeed when X is a decimal number, so a failed measurement can never compare as 0.
number() {
  [[ $1 =~ ^[0-9]+(\.[0-9]+)?$ ]]
}

# at_least A FACTOR B: succeed when A >= FACTOR * B (decimal arithmetic in awk).
at_least() {
  number "$1" && number "$3" || return 1
  awk -v a="$1" -v f="$2" -v b="$3" 'BEGIN { exit !(a >= f * b) }'
}

# at_most A FACTOR B: succeed when A <= FACTOR * B.
at_most() {
  number "$1" && number "$3" || return 1
  awk -v a="$1" -v f="$2" -v b="$3" 'BEGIN { exit !(a <= f * b) }'
}

# spawn_min MODE N MIB: print the fastest single creation of the N, in microseconds, by the C harness
# holding MIB of touched memory. Load only ever adds time, so among 100 creations at least one
# usually runs without interference, which makes the minimum a load-independent estimate of the cost.
spawn_min() {
  run "$H" spawn "$1" "$2" "$3"
  [ "$status" -eq 0 ] || return 1
  emit "$output"
  kv "$output" min_op_us
}

# ROUNDS: how many times measure repeats each measurement.
ROUNDS=3

# measure SPEC...: run every SPEC once per round, interleaved, ROUNDS times, and print the smallest
# value seen for each SPEC, in order, on one line. Use it as: m=$(measure A B); read -r a b <<<"$m".
#   loop:KIND:N[:S] per-iteration microseconds of N iterations of KIND under the shell under test,
#                   the fastest of S samples a round (default 1)
#   min:MODE:N:MIB  the fastest single creation of N by the C harness holding MIB of touched memory
# Load only ever adds time, so the minimum is the round with the least interference, and
# interleaving makes both sides of a ratio meet the same load. Only ratios with a wide true margin
# are timed (processes against in-process work, or one C primitive against another); the loop
# counts keep a test inside the 60-second bound on a heavily loaded machine.
measure() {
  local r i k cost more
  local -a f best=()
  for ((r = 0; r < ROUNDS; r++)); do
    for ((i = 1; i <= $#; i++)); do
      IFS=: read -r -a f <<<"${!i}"
      case ${f[0]} in
        loop)
          # An optional fourth field takes that many samples a round, for the short in-process
          # loops: a machine with two kinds of core can run one sample three times slower than
          # the next, and more samples make it likely that each side gets one on the fast cores.
          cost=$(loop_cost "${f[1]}" "${f[2]}") || return 1
          for ((k = 1; k < ${f[3]:-1}; k++)); do
            more=$(loop_cost "${f[1]}" "${f[2]}") || return 1
            if at_least "$cost" 1 "$more"; then cost=$more; fi
          done
          ;;
        min) cost=$(spawn_min "${f[1]}" "${f[2]}" "${f[3]}") || return 1 ;;
        *) return 1 ;;
      esac
      if [ "$r" -eq 0 ] || at_least "${best[i]}" 1 "$cost"; then
        best[i]=$cost
      fi
    done
  done
  for ((i = 1; i <= $#; i++)); do
    emit "min ${!i} us=${best[i]}"
  done
  printf '%s\n' "${best[*]}"
}

# loop_cost KIND N: print the per-iteration microseconds of a loop of KIND under the shell under test.
loop_cost() {
  run_lab "$PROBE" loop "$1" "$2" "$H"
  [ "$status" -eq 0 ] || return 1
  emit "$output"
  kv "$output" per_iter_us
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
  m=$(measure loop:builtin:2000:4 loop:external:50)
  read -r builtin external <<<"$m"
  at_least "$external" 20 "$builtin"
}

@test "a shell function call is cheap: it stays within 30 builtins and far below an external" {
  build_harness
  # The empty loop is not compared with the builtin loop: the two differ by one ':' an iteration,
  # well inside the factor of three that separates the same loop on the two kinds of core of
  # Apple silicon (and of the matrix's virtual machine), so wall-clock samples cannot order them.
  m=$(measure loop:builtin:2000:4 loop:function:2000:4 loop:external:50)
  read -r builtin function_call external <<<"$m"
  at_most "$function_call" 30 "$builtin"
  at_most "$function_call" 0.1 "$external"
}

@test "fork without exec: subshell and command substitution of a builtin cost a fork (virtual in ksh93)" {
  build_harness
  family=$(lab_shell_family)
  case $family in
    ksh93)
      # ksh93 runs a subshell or a builtin command substitution inside the same process, so they
      # are timed like the other in-process kinds.
      m=$(measure loop:builtin:2000:4 loop:subshell:2000:4 loop:comsub-builtin:2000:4)
      read -r builtin subshell comsub <<<"$m"
      at_most "$subshell" 1 150
      at_most "$comsub" 1 150
      ;;
    bash | zsh | zsh-sh | dash | yash | busybox | posh | mksh)
      m=$(measure loop:builtin:2000:4 loop:subshell:60 loop:comsub-builtin:60)
      read -r builtin subshell comsub <<<"$m"
      at_least "$subshell" 10 "$builtin"
      at_least "$comsub" 10 "$builtin"
      ;;
    *) false ;;
  esac
}

@test "a two-stage pipeline of builtins costs at least 10 builtins: every stage is a process" {
  build_harness
  m=$(measure loop:builtin:2000:4 loop:pipeline:60)
  read -r builtin pipeline <<<"$m"
  at_least "$pipeline" 10 "$builtin"
}

@test "command substitution of an external command costs one external, not two: one process runs it, a direct child" {
  # Counted, not timed: the processes are what the cost model multiplies, and comparing the times
  # of two process-creating constructs is at the mercy of whatever else wants the CPUs.
  run_lab "$PROBE" count comsub-external 20
  [ "$status" -eq 0 ]
  emit "$output"
  [ "$output" = "kind=comsub-external n=20 processes=20 direct=20" ]
}

@test "model check: a loop of N external commands is N fork-plus-execs of direct children, the unit tests 9 to 11 time in C" {
  run_lab "$PROBE" count external 20
  [ "$status" -eq 0 ]
  emit "$output"
  [ "$output" = "kind=external n=20 processes=20 direct=20" ]
}

@test "exec is the expensive half: fork+exec costs at least 1.5 times fork alone" {
  build_harness
  # The harness alternates the two modes in one process and keeps the fastest of each, so both
  # sample the same moments and the same kind of core; three runs of 50 pairs.
  local r fork_only=-1 fork_exec=-1 a b
  for r in 1 2 3; do
    run "$H" race fork forkexec 50
    [ "$status" -eq 0 ]
    emit "$output"
    a=$(kv "$output" min_a_us)
    b=$(kv "$output" min_b_us)
    if [ "$fork_only" -lt 0 ] || [ "$a" -lt "$fork_only" ]; then fork_only=$a; fi
    if [ "$fork_exec" -lt 0 ] || [ "$b" -lt "$fork_exec" ]; then fork_exec=$b; fi
  done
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

@test "parent size: fork cost tracks resident memory on Linux, not proportionally on macOS; posix_spawn stays flat" {
  build_harness
  # The fastest single creation of each kind is compared. A machine with two kinds of core can
  # still run every sample of one kind on the slower cores, so the flatness bounds leave room for
  # a factor of about 3.5 (the same bare fork measured 0.5 ms and 1.8 ms as its fastest creation
  # on an M3 Pro an hour apart).
  case $(uname -s) in
    Linux)
      m=$(measure min:fork:50:0 min:fork:50:256 min:spawn:50:0 min:spawn:50:256)
      read -r small large spawn_small spawn_large <<<"$m"
      # fork(2): the cost is duplicating the parent's page tables, about 30x for 256 MiB.
      at_least "$large" 1.5 "$small"
      ;;
    Darwin)
      m=$(measure min:fork:50:64 min:fork:50:1024 min:spawn:50:64 min:spawn:50:1024)
      read -r small large spawn_small spawn_large <<<"$m"
      # Sixteen times the resident memory is nowhere near sixteen times the fork cost
      # (0.6x to 3.5x measured).
      at_most "$large" 6 "$small"
      ;;
    *) false ;;
  esac
  at_most "$spawn_large" 4 "$spawn_small"
}

@test "pipe crossings: the cost is per write call first and per byte second" {
  build_harness
  total=262144
  run "$H" pipe 4096 "$total"
  [ "$status" -eq 0 ]
  emit "$output"
  expect_kv "$output" writes 64
  # The best of three interleaved runs of each: once the 64 KiB pipe is full the writer waits for
  # the reader to be scheduled, and on a loaded machine that wait, not the copying, can dominate
  # a single run of the large chunks.
  local r slow=0 fast=0 v
  for r in 1 2 3; do
    run "$H" pipe 1 "$total"
    [ "$status" -eq 0 ]
    emit "$output"
    expect_kv "$output" writes 262144
    v=$(kv "$output" mb_per_s)
    if at_least "$v" 1 "$slow"; then slow=$v; fi
    run "$H" pipe 65536 "$total"
    [ "$status" -eq 0 ]
    emit "$output"
    expect_kv "$output" writes 4
    v=$(kv "$output" mb_per_s)
    if at_least "$v" 1 "$fast"; then fast=$v; fi
  done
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
  # ksh93u+ 2012 keeps even that subshell virtual and forks the command itself; ksh93u+m forks
  # the subshell (both measured).
  family=$(lab_shell_family)
  version=$(lab_shell_version)
  case $family:$version in
    ksh93:*93u+m*)
      expect_where subshell-trap nested
      expect_where comsub-trap nested
      ;;
    ksh93:*)
      expect_where subshell-trap direct
      expect_where comsub-trap direct
      ;;
    *)
      expect_where subshell-trap nested
      expect_where comsub-trap nested
      ;;
  esac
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
