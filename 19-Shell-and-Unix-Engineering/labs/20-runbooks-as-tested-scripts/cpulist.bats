#!/usr/bin/env bats
# Tests for cpulist.sh: the CPU-list algebra the runbook builds its plan from.

setup() {
  load ../lib/lab
  CPULIST="$BATS_TEST_DIRNAME/cpulist.sh"
}

@test "norm sorts, de-duplicates and merges ranges" {
  run_lab "$CPULIST" norm '3,1-2,2,7,5-6'
  [ "$status" -eq 0 ]
  [ "$output" = "1-3,5-7" ]
}

@test "norm keeps a singleton as a bare number and a gap as two items" {
  run_lab "$CPULIST" norm '0,2'
  [ "$status" -eq 0 ]
  [ "$output" = "0,2" ]
}

@test "norm tolerates blanks, empty items and leading zeros" {
  run_lab "$CPULIST" norm ' 0 - 1 ,, 03 '
  # a blank inside a range is removed before the range is parsed
  [ "$status" -eq 0 ]
  [ "$output" = "0-1,3" ]
}

@test "the empty list is the empty set and prints an empty line" {
  run_lab "$CPULIST" norm ''
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
  run_lab "$CPULIST" count ''
  [ "$status" -eq 0 ]
  [ "$output" = "0" ]
}

@test "and is the intersection" {
  run_lab "$CPULIST" and '0-7' '2-3,6,9'
  [ "$status" -eq 0 ]
  [ "$output" = "2-3,6" ]
}

@test "and of disjoint lists is empty" {
  run_lab "$CPULIST" and '0-1' '2-3'
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "sub removes the second list from the first" {
  run_lab "$CPULIST" sub '0-7' '2-3,6'
  [ "$status" -eq 0 ]
  [ "$output" = "0-1,4-5,7" ]
}

@test "sub of a superset is empty and sub of nothing is the identity" {
  run_lab "$CPULIST" sub '2-3' '0-7'
  [ "$output" = "" ]
  run_lab "$CPULIST" sub '2-3' ''
  [ "$output" = "2-3" ]
}

@test "count counts members of a large range" {
  run_lab "$CPULIST" count '0-1023'
  [ "$status" -eq 0 ]
  [ "$output" = "1024" ]
}

@test "a reversed range is rejected with status 2 and no stdout" {
  run_lab "$CPULIST" norm '3-1'
  [ "$status" -eq 2 ]
  [ "$output" = "cpulist: invalid CPU list" ]
}

@test "non-numeric input is rejected in either operand of a binary operation" {
  run_lab "$CPULIST" norm '0-x'
  [ "$status" -eq 2 ]
  run_lab "$CPULIST" and '0-3' 'a'
  [ "$status" -eq 2 ]
  run_lab "$CPULIST" sub '0-3,-1' '2'
  [ "$status" -eq 2 ]
}

@test "wrong argument counts and unknown operations print usage with status 2" {
  run_lab "$CPULIST"
  [ "$status" -eq 2 ]
  run_lab "$CPULIST" and '0-3'
  [ "$status" -eq 2 ]
  run_lab "$CPULIST" norm '0' '1'
  [ "$status" -eq 2 ]
  run_lab "$CPULIST" union '0' '1'
  [ "$status" -eq 2 ]
}

@test "every installed awk gives the same answers" {
  local a wrapper awks seen=0
  awks=$(lab_awks)
  while IFS= read -r a; do
    case $a in
      "busybox awk")
        # a wrapper keeps the command a single word, so native zsh needs no field splitting
        wrapper=$BATS_TEST_TMPDIR/busybox-awk
        # shellcheck disable=SC2016 # "$@" belongs to the wrapper script
        printf '#!/bin/sh\nexec busybox awk "$@"\n' >"$wrapper"
        chmod +x "$wrapper"
        a=$wrapper
        ;;
      *) ;;
    esac
    CPULIST_AWK=$a run_lab "$CPULIST" sub '0-15' '2-3,8-11'
    [ "$status" -eq 0 ]
    [ "$output" = "0-1,4-7,12-15" ]
    seen=$((seen + 1))
  done <<<"$awks"
  [ "$seen" -ge 1 ]
}
