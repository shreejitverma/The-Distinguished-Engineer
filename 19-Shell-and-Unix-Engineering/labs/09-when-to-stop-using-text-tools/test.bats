#!/usr/bin/env bats
# test.bats - Verify failure modes of text tools on structured data

setup() {
  load ../lib/lab
  DEMO="$BATS_TEST_DIRNAME/demo.sh"
}

@test "csv mode exposes RFC 4180 line and delimiter corruption" {
  run_lab "$DEMO" csv
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "NAIVE_LINE_COUNT: 5" ]
  [ "${lines[1]}" = "LOGICAL_RECORD_COUNT: 3" ]
  [ "${lines[2]}" = "NAIVE_ROW2_ORPHAN_FIELD:  with comma\"" ]
}

@test "json mode exposes hierarchy and multiline regex mismatches" {
  run_lab "$DEMO" json
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = 'GREP_MATCH_FIRST: "status": "maintenance"' ]
  [ "${lines[1]}" = "GREP_MULTILINE_MATCHES: 0" ]
}

@test "precision mode demonstrates 64-bit integer truncation in awk" {
  run_lab "$DEMO" precision
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "ORIGINAL: 9007199254740993" ]
  [ "${lines[1]}" = "AWK_FLOAT_ROUNDED: 9007199254740992" ]
  [ "${lines[2]}" = "COLLISION_DETECTED: 1" ]
}

@test "trailing mode demonstrates silent drop of incomplete final line" {
  run_lab "$DEMO" trailing
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "NAIVE_RECORDS_READ: 2" ]
  [ "${lines[1]}" = "SAFE_RECORDS_READ: 3" ]
}

@test "full demo runs and outputs all four demonstration sections" {
  run_lab "$DEMO" all
  [ "$status" -eq 0 ]
  case "$output" in
    *"DEMO 1: CSV"*"DEMO 2: JSON"*"DEMO 3: AWK"*"DEMO 4: POSIX READ"*)
      true
      ;;
    *)
      false
      ;;
  esac
}
