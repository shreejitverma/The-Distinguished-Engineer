#!/usr/bin/env bats
# Tests for irqpin.sh, a runbook written as a script: every state it reads and writes is a
# directory a test can replace (RB_SYS, RB_PROC, RB_STATE), and every external command it
# calls (logger) is found through PATH, so a stub in front of PATH stands in for it.

setup() {
  load ../lib/lab
  IRQPIN="$BATS_TEST_DIRNAME/irqpin.sh"
  RB_SYS="$BATS_TEST_TMPDIR/sys"
  RB_PROC="$BATS_TEST_TMPDIR/proc"
  RB_STATE="$BATS_TEST_TMPDIR/state"
  export RB_SYS RB_PROC RB_STATE
  LOGGER_LOG="$BATS_TEST_TMPDIR/logger.log"
  export LOGGER_LOG
  : >"$LOGGER_LOG"
  STUBS="$BATS_TEST_TMPDIR/stubs"
  mkdir -p "$STUBS"
  # shellcheck disable=SC2016 # the stub's expansions belong to the stub
  stub_logger 'printf "%s\n" "$*" >>"$LOGGER_LOG"'
  PATH="$STUBS:$PATH"
  export PATH
  mkfix
}

# stub_logger BODY: replace the logger found through PATH with a script running BODY.
stub_logger() {
  printf '#!/bin/sh\n%s\n' "$1" >"$STUBS/logger"
  chmod +x "$STUBS/logger"
}

# irq NUMBER LIST: create one fixture IRQ with its affinity list.
irq() {
  mkdir -p "$RB_PROC/irq/$1"
  printf '%s\n' "$2" >"$RB_PROC/irq/$1/smp_affinity_list"
}

aff_is() {
  local got
  got=$(cat "$RB_PROC/irq/$1/smp_affinity_list")
  [ "$got" = "$2" ]
}

# file_is FILE TEXT: succeed if FILE holds exactly TEXT (trailing newlines ignored).
file_is() {
  local got
  got=$(cat "$1")
  [ "$got" = "$2" ]
}

# snap_is TEXT / snap_isnt TEXT: compare the current fixture values with an earlier snapshot.
snap_is() {
  local now
  now=$(snapshot)
  [ "$now" = "$1" ]
}

snap_isnt() {
  local now
  now=$(snapshot)
  [ "$now" != "$1" ]
}

# mkfix: 4 CPUs, CPUs 2-3 isolated, four IRQs of which three may run on an isolated CPU.
mkfix() {
  mkdir -p "$RB_SYS/devices/system/cpu"
  printf '2-3\n' >"$RB_SYS/devices/system/cpu/isolated"
  printf '0-3\n' >"$RB_SYS/devices/system/cpu/online"
  irq 24 0-3
  irq 25 2-3
  irq 26 0-1
  irq 30 3
  # /proc/irq also holds files and numbered directories without an affinity list
  printf 'f\n' >"$RB_PROC/irq/default_smp_affinity"
  mkdir -p "$RB_PROC/irq/27"
}

# snapshot: every fixture affinity value, one per line, for before/after comparison.
snapshot() {
  local f v
  for f in "$RB_PROC"/irq/[0-9]*/smp_affinity_list; do
    IFS= read -r v <"$f"
    printf '%s=%s\n' "${f#"$RB_PROC"/irq/}" "$v"
  done
}

# has TEXT: succeed if $output contains TEXT (a [[ ]] would not fail a test on bash 3.2).
has() {
  case $output in
    *"$1"*) return 0 ;;
    *) return 1 ;;
  esac
}

DRIFT_LINES=$'isolated=2-3 housekeeping=0-1\nirq 24: 0-3 -> 0-1\nirq 25: 2-3 -> 0-1\nirq 30: 3 -> 0-1\nirqs=4'

@test "no arguments, an unknown mode and an unknown flag are usage errors that touch nothing" {
  before=$(snapshot)
  run_lab "$IRQPIN"
  [ "$status" -eq 2 ]
  has "usage: irqpin.sh check|plan|apply|rollback"
  has "RESULT mode=none drift=0 changed=0 status=usage"
  run_lab "$IRQPIN" frobnicate
  [ "$status" -eq 2 ]
  run_lab "$IRQPIN" check --bogus
  [ "$status" -eq 2 ]
  snap_is "$before"
  [ ! -e "$RB_STATE" ]
}

@test "check reports drift with status 1 and leaves no trace" {
  before=$(snapshot)
  run_lab "$IRQPIN" check
  [ "$status" -eq 1 ]
  [ "$output" = "$DRIFT_LINES
RESULT mode=check drift=3 changed=0 status=drift" ]
  snap_is "$before"
  [ ! -s "$LOGGER_LOG" ]
  [ ! -e "$RB_STATE" ]
}

@test "check on a clean system exits 0" {
  irq 24 0-1
  irq 25 0-1
  irq 30 1
  run_lab "$IRQPIN" check
  [ "$status" -eq 0 ]
  has "irqs=4"
  has "RESULT mode=check drift=0 changed=0 status=clean"
}

@test "plan prints the same plan as check, always exits 0 and writes nothing" {
  before=$(snapshot)
  run_lab "$IRQPIN" plan --yes
  [ "$status" -eq 0 ]
  [ "$output" = "$DRIFT_LINES
RESULT mode=plan drift=3 changed=0 status=planned" ]
  snap_is "$before"
  [ ! -s "$LOGGER_LOG" ]
  [ ! -e "$RB_STATE" ]
}

@test "apply without --yes refuses with status 2 and changes nothing" {
  before=$(snapshot)
  run_lab "$IRQPIN" apply
  [ "$status" -eq 2 ]
  has "rerun with --yes"
  has "status=needs-yes"
  snap_is "$before"
  [ ! -e "$RB_STATE/undo" ]
  [ ! -e "$RB_STATE/lock" ]
}

@test "apply --yes writes the plan, journals the old values first and releases the lock" {
  run_lab "$IRQPIN" apply --yes
  [ "$status" -eq 0 ]
  has "RESULT mode=apply drift=3 changed=3 status=applied"
  aff_is 24 0-1
  aff_is 25 0-1
  aff_is 26 0-1
  aff_is 30 0-1
  file_is "$RB_STATE/undo" "24 0-3 0-1
25 2-3 0-1
30 3 0-1"
  [ ! -e "$RB_STATE/lock" ]
  file_is "$LOGGER_LOG" "-t irqpin irq 24 0-3 -> 0-1
-t irqpin irq 25 2-3 -> 0-1
-t irqpin irq 30 3 -> 0-1"
}

@test "the plan lines are exactly the lines apply acts on" {
  run_lab "$IRQPIN" plan
  planned=$(printf '%s\n' "$output" | grep '^irq [0-9]*:')
  run_lab "$IRQPIN" apply --yes
  [ "$status" -eq 0 ]
  applied=$(printf '%s\n' "$output" | grep '^irq [0-9]*:')
  [ -n "$planned" ]
  [ "$planned" = "$applied" ]
}

@test "a second apply is a no-op: nothing to do, journal and files unchanged" {
  run_lab "$IRQPIN" apply --yes
  [ "$status" -eq 0 ]
  journal=$(cat "$RB_STATE/undo")
  after=$(snapshot)
  : >"$LOGGER_LOG"
  run_lab "$IRQPIN" apply --yes
  [ "$status" -eq 0 ]
  has "nothing to do"
  has "RESULT mode=apply drift=0 changed=0 status=nothing-to-do"
  file_is "$RB_STATE/undo" "$journal"
  snap_is "$after"
  [ ! -s "$LOGGER_LOG" ]
}

@test "apply with no drift needs no --yes" {
  irq 24 0-1
  irq 25 0-1
  irq 30 1
  run_lab "$IRQPIN" apply
  [ "$status" -eq 0 ]
  has "status=nothing-to-do"
}

@test "rollback restores every IRQ and a second rollback is a no-op" {
  original=$(snapshot)
  run_lab "$IRQPIN" apply --yes
  [ "$status" -eq 0 ]
  snap_isnt "$original"
  run_lab "$IRQPIN" rollback
  [ "$status" -eq 0 ]
  has "rollback: irq 25 0-1 -> 2-3"
  has "RESULT mode=rollback drift=0 changed=3 status=rolled-back"
  snap_is "$original"
  [ ! -e "$RB_STATE/undo" ]
  [ -f "$RB_STATE/undo.done" ]
  [ ! -e "$RB_STATE/lock" ]
  run_lab "$IRQPIN" rollback
  [ "$status" -eq 0 ]
  has "status=nothing-to-roll-back"
  snap_is "$original"
}

@test "rollback after two applies restores the value from before the first change" {
  original=$(snapshot)
  run_lab "$IRQPIN" apply --yes
  [ "$status" -eq 0 ]
  # something else moves IRQ 24 back onto an isolated CPU, and the runbook fixes it again
  irq 24 2
  run_lab "$IRQPIN" apply --yes
  [ "$status" -eq 0 ]
  n=$(grep -c '^24 ' "$RB_STATE/undo")
  [ "$n" -eq 2 ]
  run_lab "$IRQPIN" rollback
  [ "$status" -eq 0 ]
  aff_is 24 0-3
  snap_is "$original"
}

@test "a plan larger than --max-changes is refused before any write" {
  before=$(snapshot)
  run_lab "$IRQPIN" apply --yes --max-changes 2
  [ "$status" -eq 5 ]
  has "more than --max-changes 2"
  has "status=too-many-changes"
  snap_is "$before"
  [ ! -e "$RB_STATE/undo" ]
  [ ! -e "$RB_STATE/lock" ]
  [ ! -s "$LOGGER_LOG" ]
}

@test "a plan exactly as large as --max-changes is allowed" {
  run_lab "$IRQPIN" apply --yes --max-changes 3
  [ "$status" -eq 0 ]
  has "changed=3 status=applied"
}

@test "--max-changes needs a non-negative integer" {
  run_lab "$IRQPIN" apply --yes --max-changes x
  [ "$status" -eq 2 ]
  run_lab "$IRQPIN" apply --yes --max-changes
  [ "$status" -eq 2 ]
  run_lab "$IRQPIN" apply --yes --max-changes -1
  [ "$status" -eq 2 ]
}

@test "preconditions: an unreadable, empty or malformed isolated list stops every mode with status 3" {
  before=$(snapshot)
  iso="$RB_SYS/devices/system/cpu/isolated"
  : >"$iso"
  run_lab "$IRQPIN" apply --yes
  [ "$status" -eq 3 ]
  has "no CPU is isolated"
  has "status=nothing-isolated"
  printf 'x-y\n' >"$iso"
  run_lab "$IRQPIN" check
  [ "$status" -eq 3 ]
  has "status=bad-isolated-list"
  rm "$iso"
  run_lab "$IRQPIN" plan
  [ "$status" -eq 3 ]
  has "status=no-isolated-file"
  snap_is "$before"
  [ ! -e "$RB_STATE/undo" ]
}

@test "preconditions: with no housekeeping CPU there is nowhere to move an IRQ" {
  before=$(snapshot)
  printf '0-3\n' >"$RB_SYS/devices/system/cpu/isolated"
  run_lab "$IRQPIN" apply --yes
  [ "$status" -eq 3 ]
  has "no housekeeping CPU"
  has "status=no-housekeeping"
  snap_is "$before"
}

@test "a live lock holder blocks apply and rollback, and the loser leaves the lock alone" {
  before=$(snapshot)
  mkdir -p "$RB_STATE/lock"
  printf '%s\n' "$$" >"$RB_STATE/lock/pid"
  run_lab "$IRQPIN" apply --yes
  [ "$status" -eq 6 ]
  has "lock held by pid $$"
  has "status=lock-held"
  run_lab "$IRQPIN" rollback
  [ "$status" -eq 6 ]
  file_is "$RB_STATE/lock/pid" "$$"
  snap_is "$before"
  [ ! -e "$RB_STATE/undo" ]
}

@test "a lock whose holder is gone is reported as stale and is not stolen" {
  /bin/sh -c 'exit 0' &
  dead=$!
  wait "$dead"
  mkdir -p "$RB_STATE/lock"
  printf '%s\n' "$dead" >"$RB_STATE/lock/pid"
  run_lab "$IRQPIN" apply --yes
  [ "$status" -eq 6 ]
  has "stale lock (holder $dead is gone)"
  has "status=lock-stale"
  file_is "$RB_STATE/lock/pid" "$dead"
}

@test "the read-only modes take no lock, so an operator can look while a change runs" {
  mkdir -p "$RB_STATE/lock"
  printf '%s\n' "$$" >"$RB_STATE/lock/pid"
  run_lab "$IRQPIN" check
  [ "$status" -eq 1 ]
  run_lab "$IRQPIN" plan
  [ "$status" -eq 0 ]
  file_is "$RB_STATE/lock/pid" "$$"
}

@test "TERM between steps runs the trap: status 143, lock released, a rerun resumes and rollback is whole" {
  original=$(snapshot)
  # the stub signals the runbook shell, its parent, and exits; the trap runs after the stub returns
  # shellcheck disable=SC2016 # the stub's expansions belong to the stub
  stub_logger 'printf "%s\n" "$*" >>"$LOGGER_LOG"
kill -TERM "$PPID"'
  run_lab "$IRQPIN" apply --yes
  [ "$status" -eq 143 ]
  has "irqpin: interrupted by TERM"
  case $output in
    *RESULT*) false ;;
    *) ;;
  esac
  [ ! -e "$RB_STATE/lock" ]
  aff_is 24 0-1
  aff_is 25 2-3
  n=$(grep -c '' "$RB_STATE/undo")
  [ "$n" -eq 1 ]
  # shellcheck disable=SC2016 # the stub's expansions belong to the stub
  stub_logger 'printf "%s\n" "$*" >>"$LOGGER_LOG"'
  run_lab "$IRQPIN" apply --yes
  [ "$status" -eq 0 ]
  has "RESULT mode=apply drift=2 changed=2 status=applied"
  run_lab "$IRQPIN" rollback
  [ "$status" -eq 0 ]
  snap_is "$original"
}

@test "a change that does not stick fails verification: status 4, journal kept, lock released" {
  # the stub plays a competing writer: it puts the old value back right after the runbook's write
  # shellcheck disable=SC2016 # the stub's expansions belong to the stub
  stub_logger 'printf "%s\n" "$*" >>"$LOGGER_LOG"
printf "0-3\n" >"$RB_PROC/irq/24/smp_affinity_list"'
  run_lab "$IRQPIN" apply --yes
  [ "$status" -eq 4 ]
  has "irq 24 reads '0-3' after the write, wanted '0-1'"
  has "RESULT mode=apply drift=3 changed=0 status=verify-failed"
  file_is "$RB_STATE/undo" "24 0-3 0-1"
  aff_is 25 2-3
  [ ! -e "$RB_STATE/lock" ]
}

@test "a multi-range isolated list and a multi-range target are handled" {
  printf '1,3-4\n' >"$RB_SYS/devices/system/cpu/isolated"
  printf '0-7\n' >"$RB_SYS/devices/system/cpu/online"
  rm -rf "$RB_PROC/irq"
  irq 40 0-7
  irq 41 1,3
  irq 42 6-7
  run_lab "$IRQPIN" check
  [ "$status" -eq 1 ]
  [ "$output" = "isolated=1,3-4 housekeeping=0,2,5-7
irq 40: 0-7 -> 0,2,5-7
irq 41: 1,3 -> 0,2,5-7
irqs=3
RESULT mode=check drift=2 changed=0 status=drift" ]
}

@test "check reports a clean system when there are no numbered IRQs" {
  mv "$RB_PROC/irq" "$RB_PROC/irq-fixture"
  mkdir "$RB_PROC/irq"
  run_lab "$IRQPIN" check
  [ "$status" -eq 0 ]
  [ "$output" = "isolated=2-3 housekeeping=0-1
irqs=0
RESULT mode=check drift=0 changed=0 status=clean" ]
}
