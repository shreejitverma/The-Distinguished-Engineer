#!/usr/bin/env bats
# Tests for jq language semantics, execution engine, and jq_filter.sh probe.

setup() {
  load ../lib/lab
  FILTER_SCRIPT="$BATS_TEST_DIRNAME/jq_filter.sh"
}

@test "jq_filter requires minimum severity and environment arguments" {
  run_lab "$FILTER_SCRIPT"
  [ "$status" -eq 2 ]
  [[ "$output" =~ Usage: ]]
}

@test "jq_filter extracts matching events in TSV format with defaults" {
  cat <<'EOF' >"$BATS_TEST_TMPDIR/events.json"
{
  "events": [
    {"id": "ev-101", "env": "prod", "service": "auth", "severity": 4, "tags": ["auth", "p0"]},
    {"id": "ev-102", "env": "staging", "service": "billing", "severity": 5, "tags": ["billing"]},
    {"id": "ev-103", "env": "prod", "severity": 2, "tags": ["cache"]},
    {"id": "ev-104", "env": "prod", "service": "api", "severity": 4}
  ]
}
EOF

  run_lab "$FILTER_SCRIPT" 3 prod "$BATS_TEST_TMPDIR/events.json"
  [ "$status" -eq 0 ]

  expected=$(printf 'ev-101\tprod\tauth\t4\tauth,p0\nev-104\tprod\tapi\t4\t')
  [ "$output" = "$expected" ]
}

@test "safe parameter binding via --arg prevents filter injection" {
  cat <<'EOF' >"$BATS_TEST_TMPDIR/users.json"
[
  {"name": "alice", "role": "admin"},
  {"name": "bob\"; select(true); \"", "role": "guest"}
]
EOF

  # Injection payload attempting to breakout of string comparison
  malicious_name='bob"; select(true); "'

  # Safe --arg query
  # shellcheck disable=SC2016 # literal script for run_lab_c
  run_lab_c '
    name="$1"
    file="$2"
    jq -r --arg n "$name" ".[] | select(.name == \$n) | .role" "$file"
  ' sh "$malicious_name" "$BATS_TEST_TMPDIR/users.json"

  [ "$status" -eq 0 ]
  [ "$output" = "guest" ]
}

@test "jq -e exit status distinguishes success, false/null, and empty streams" {
  # Match found: exit 0
  run_lab_c 'jq -e -n "true"'
  [ "$status" -eq 0 ]

  # Result is false: exit 1
  run_lab_c 'jq -e -n "false"'
  [ "$status" -eq 1 ]

  # Result is null: exit 1
  run_lab_c 'jq -e -n "null"'
  [ "$status" -eq 1 ]

  # Empty stream: exit 4
  run_lab_c 'jq -e -n "empty"'
  [ "$status" -eq 4 ]
}

@test "jq compile and parse errors return distinct non-zero exit codes" {
  # Compile syntax error: exit 3
  run_lab_c 'jq ".[invalid" </dev/null 2>/dev/null'
  [ "$status" -eq 3 ]

  # JSON parse error: exit 5
  run_lab_c 'printf "{\"bad\": " | jq "." 2>/dev/null'
  [ "$status" -eq 5 ]
}

@test "generator cartesian product evaluates across binary operators" {
  run_lab_c 'jq -c -n "[(1, 2) * (10, 20)]"'
  [ "$status" -eq 0 ]
  [ "$output" = "[10,20,20,40]" ]
}

@test "boolean coercion treats only false and null as falsy" {
  run_lab_c 'jq -c -n "[if 0 then 1 else 0 end, if \"\" then 1 else 0 end, if [] then 1 else 0 end, if {} then 1 else 0 end, if false then 1 else 0 end, if null then 1 else 0 end]"'
  [ "$status" -eq 0 ]
  [ "$output" = "[1,1,1,1,0,0]" ]
}

@test "64-bit integer arithmetic loses precision past 2^53 - 1" {
  # 9007199254740993 is 2^53 + 1
  run_lab_c 'jq -n "9007199254740993 + 0"'
  [ "$status" -eq 0 ]
  # IEEE 754 double precision rounds off least significant bit
  [ "$output" = "9007199254740992" ]
}
