#!/usr/bin/env bats
# Tests for the Shell Mastery Study Plan lab: the prerequisite graph and the executable gates.

setup() {
  load ../lib/lab
  PLAN="$BATS_TEST_DIRNAME/plan_graph.sh"
  GATES="$BATS_TEST_DIRNAME/gates.sh"
  export TMPDIR="$BATS_TEST_TMPDIR"
  unset PLAN_EDGES
  printf 'a b\nb c\nc a\n' >"$BATS_TEST_TMPDIR/cycle.edges"
  printf 'a b\nb c\n' >"$BATS_TEST_TMPDIR/chain.edges"
}

# gate_line GATE: run one gate under the shell under test.
gate_line() {
  run_lab "$GATES" "$1"
}

@test "nodes lists 27 folders holding 376 notes" {
  run_lab "$PLAN" nodes
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 27 ]
  total=$(printf '%s\n' "$output" | awk '{ n += $2 } END { print n }')
  [ "$total" = 376 ]
}

@test "edges has 14 hard pairs and 51 pairs in all, and rejects an unknown kind" {
  run_lab "$PLAN" edges hard
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 14 ]
  run_lab "$PLAN" edges all
  [ "${#lines[@]}" -eq 51 ]
  run_lab "$PLAN" edges bogus
  [ "$status" -eq 2 ]
}

@test "order names every folder exactly once" {
  run_lab "$PLAN" order
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 27 ]
  sorted=$(printf '%s\n' "$output" | sort -u)
  distinct=$(printf '%s\n' "$sorted" | awk 'END { print NR }')
  [ "$distinct" -eq 27 ]
}

@test "verify accepts the tsort order of the real plan, hard pairs and all pairs" {
  run_lab "$PLAN" verify all
  [ "$status" -eq 0 ]
  [ "$output" = "ok 51 pairs" ]
  run_lab "$PLAN" verify hard
  [ "$status" -eq 0 ]
  [ "$output" = "ok 14 pairs" ]
}

@test "check rejects the reverse of a valid order" {
  run_lab "$PLAN" order
  printf '%s\n' "$output" | awk '{ a[NR] = $0 } END { for (i = NR; i >= 1; i--) print a[i] }' >"$BATS_TEST_TMPDIR/reversed"
  run_lab "$PLAN" check "$BATS_TEST_TMPDIR/reversed" all
  [ "$status" -eq 1 ]
  case $output in
    *violation*) ;;
    *) false ;;
  esac
}

@test "check reports a folder that the order file omits" {
  printf '01\n03\n' >"$BATS_TEST_TMPDIR/short"
  run_lab "$PLAN" check "$BATS_TEST_TMPDIR/short" hard
  [ "$status" -eq 1 ]
  case $output in
    *missing*) ;;
    *) false ;;
  esac
}

@test "a cycle is caught by verify, whatever exit status tsort gives" {
  PLAN_EDGES="$BATS_TEST_TMPDIR/cycle.edges" run_lab "$PLAN" verify
  [ "$status" -eq 1 ]
  case $output in
    *violation*) ;;
    *) false ;;
  esac
  PLAN_EDGES="$BATS_TEST_TMPDIR/chain.edges" run_lab "$PLAN" verify
  [ "$status" -eq 0 ]
  [ "$output" = "ok 2 pairs" ]
}

@test "tsort still prints every node of a cycle, so only the order check can tell" {
  # Where the shell under test finds no tsort, the only measured cause is a BusyBox build
  # without the applet (Alpine); assert that, then the awk stand-in must behave the same.
  run_lab_c 'command -v tsort'
  if [ "$status" -ne 0 ]; then
    run_lab_c 'busybox --list'
    [ "$status" -eq 0 ]
    for line in "${lines[@]}"; do
      [ "$line" != tsort ]
    done
  fi
  PLAN_EDGES="$BATS_TEST_TMPDIR/cycle.edges" run_lab "$PLAN" order
  printed=0
  for line in "${lines[@]}"; do
    case $line in
      a | b | c) printed=$((printed + 1)) ;;
      *) ;;
    esac
  done
  [ "$printed" -eq 3 ]
}

@test "levels layers the graph into six waves, and 01 is the only wave-0 folder" {
  run_lab "$PLAN" levels all
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 27 ]
  [ "${lines[0]}" = "01 0" ]
  waves=$(printf '%s\n' "$output" | awk '$2 > m { m = $2 } END { print m + 1 }')
  [ "$waves" -eq 6 ]
  zero=$(printf '%s\n' "$output" | awk '$2 == 0 { n++ } END { print n }')
  [ "$zero" -eq 1 ]
  case $output in
    *"20 5"*) ;;
    *) false ;;
  esac
  case $output in
    *"27 5"*) ;;
    *) false ;;
  esac
}

@test "levels over the hard pairs puts 08 and 17 two waves after 01 and 03" {
  run_lab "$PLAN" levels hard
  [ "$status" -eq 0 ]
  case $output in
    *"08 2"*) ;;
    *) false ;;
  esac
  case $output in
    *"17 2"*) ;;
    *) false ;;
  esac
}

@test "levels fails on a cycle instead of looping" {
  PLAN_EDGES="$BATS_TEST_TMPDIR/cycle.edges" run_lab "$PLAN" levels
  [ "$status" -eq 1 ]
  case $output in
    *cycle*) ;;
    *) false ;;
  esac
}

@test "track lists the folders of each track and rejects an unknown track" {
  run_lab "$PLAN" track sde
  [ "$output" = "01 03 04 07 08 13 14 17 25" ]
  run_lab "$PLAN" track lowlat
  [ "$output" = "01 02 03 04 07 08 12 13 14 15 16 17 20 25" ]
  run_lab "$PLAN" track cloud
  [ "$output" = "01 03 10 11 12 13 15 17 18 19 20" ]
  run_lab "$PLAN" track ai
  [ "$output" = "03 13 17 22" ]
  run_lab "$PLAN" track all
  [ "$output" = "01 02 03 04 05 06 07 08 09 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27" ]
  run_lab "$PLAN" track bogus
  [ "$status" -eq 2 ]
}

@test "hours multiplies each track's notes by the per-note budget" {
  run_lab "$PLAN" hours sde 1.5
  [ "$output" = "9 folders, 176 notes, 264.0 hours" ]
  run_lab "$PLAN" hours lowlat 1.5
  [ "$output" = "14 folders, 237 notes, 355.5 hours" ]
  run_lab "$PLAN" hours cloud 1.5
  [ "$output" = "11 folders, 171 notes, 256.5 hours" ]
  run_lab "$PLAN" hours ai 1.5
  [ "$output" = "4 folders, 75 notes, 112.5 hours" ]
  run_lab "$PLAN" hours all 1.5
  [ "$output" = "27 folders, 376 notes, 564.0 hours" ]
}

@test "weeks rounds up a fractional week and keeps an exact one" {
  run_lab "$PLAN" weeks sde 1.5 10
  [ "$output" = "27 weeks" ]
  run_lab "$PLAN" weeks sde 1.5 11
  [ "$output" = "24 weeks" ]
  run_lab "$PLAN" weeks all 1.5 10
  [ "$output" = "57 weeks" ]
  run_lab "$PLAN" weeks all 1.5 20
  [ "$output" = "29 weeks" ]
}

@test "gate pid-identity: \$\$ is the parent's in a subshell and a new pid in a child shell" {
  gate_line pid-identity
  [ "$status" -eq 0 ]
  [ "$output" = "subshell-pid=same child-pid=different" ]
}

@test "gate signal-status: a child killed by SIGTERM reports a family-specific status" {
  gate_line signal-status
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | mksh | posh) [ "$output" = "killed=143 exit=143" ] ;;
    ksh93) [ "$output" = "killed=271 exit=143" ] ;;
    yash) [ "$output" = "killed=399 exit=143" ] ;;
    *) false ;;
  esac
}

@test "gate unquoted-at: native zsh does not split an unquoted \$@, every other shell does" {
  gate_line unquoted-at
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "$output" = "quoted=2 unquoted=2" ] ;;
    bash | zsh-sh | dash | busybox | mksh | posh | ksh93 | yash) [ "$output" = "quoted=2 unquoted=3" ] ;;
    *) false ;;
  esac
}

@test "gate redirect-order: redirections apply left to right" {
  gate_line redirect-order
  [ "$status" -eq 0 ]
  [ "$output" = "dup-then-null=[err] null-then-dup=[]" ]
}

@test "gate cmdsub-newlines: a command substitution strips every trailing newline" {
  gate_line cmdsub-newlines
  [ "$status" -eq 0 ]
  [ "$output" = "length=1" ]
}

@test "gate assign-status: an assignment takes the status of its command substitution" {
  gate_line assign-status
  [ "$status" -eq 0 ]
  [ "$output" = "status=5" ]
}

@test "gate errexit-exceptions: set -e is ignored in an if condition and an and-or prefix, and a pipeline's subshell still stops at false" {
  gate_line errexit-exceptions
  [ "$status" -eq 0 ]
  expected=$(printf 'in-function\nafter-and-list\ntwo')
  [ "$output" = "$expected" ]
}

@test "gate pipeline-status: the last command decides, unless pipefail exists and is on" {
  gate_line pipeline-status
  [ "$status" -eq 0 ]
  gate_out=$output
  run_lab_c '(set -o pipefail) 2>/dev/null'
  if [ "$status" -eq 0 ]; then
    [ "$gate_out" = "false-true=0 true-false=1 pipefail-false-true=1" ]
  else
    [ "$gate_out" = "false-true=0 true-false=1 pipefail-false-true=unsupported" ]
  fi
}

@test "gate exit-trap: the EXIT trap runs and the exit status survives it" {
  gate_line exit-trap
  [ "$status" -eq 3 ]
  [ "$output" = "cleanup" ]
}

@test "gates.sh rejects an unknown gate with status 2" {
  gate_line no-such-gate
  [ "$status" -eq 2 ]
}
