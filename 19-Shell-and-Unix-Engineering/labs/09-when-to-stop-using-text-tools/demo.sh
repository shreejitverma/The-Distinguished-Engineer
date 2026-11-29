#!/bin/sh
# demo.sh - Demonstrate failure modes when using line-oriented text tools
# on structured data (CSV, JSON, 64-bit IDs, and incomplete lines).
# Usage: demo.sh [csv|json|precision|trailing|all]

set -eu

mode="${1:-all}"

run_csv() {
  tmp_csv=$(mktemp)
  # Write RFC 4180 compliant CSV containing quoted multiline field and comma
  cat <<'EOF' >"$tmp_csv"
id,name,comment,status
101,alpha,"Clean record",active
102,bravo,"Line 1
Line 2, with comma",pending
103,charlie,"Single line",active
EOF

  naive_lines=$(wc -l <"$tmp_csv" | tr -d ' ')
  # cut on line 4 extracts the split second half of row 102
  naive_orphan=$(sed -n '4p' "$tmp_csv" | cut -d, -f2)

  # Awk RFC 4180 record counter tracking quote parity
  logical_records=$(awk '
    BEGIN { in_quotes = 0; records = 0 }
    {
      line = $0
      # Count double quotes in this line
      q = gsub(/"/, "\"", line)
      in_quotes = (in_quotes + q) % 2
      if (in_quotes == 0) {
        records++
      }
    }
    END {
      # Subtract header row
      print (records > 0 ? records - 1 : 0)
    }
  ' "$tmp_csv")

  rm -f "$tmp_csv"

  printf 'NAIVE_LINE_COUNT: %s\n' "$naive_lines"
  printf 'LOGICAL_RECORD_COUNT: %s\n' "$logical_records"
  printf 'NAIVE_ROW2_ORPHAN_FIELD: %s\n' "$naive_orphan"
}

run_json() {
  tmp_json=$(mktemp)
  cat <<'EOF' >"$tmp_json"
{
  "service": "auth",
  "config": {
    "status": "maintenance",
    "retry": false
  },
  "status": "operational",
  "error_log": "Warning: status is degraded in backup node"
}
EOF

  # Naive grep matches child object "status": "maintenance" first
  first_match=$(grep -o '"status": *"[^"]*"' "$tmp_json" | head -n 1)

  tmp_multi=$(mktemp)
  cat <<'EOF' >"$tmp_multi"
{
  "status":
    "operational"
}
EOF

  # Grep across newline fails to match
  multi_matches=$(grep -c '"status": *"[^"]*"' "$tmp_multi" 2>/dev/null || true)
  multi_matches=${multi_matches:-0}

  rm -f "$tmp_json" "$tmp_multi"

  printf 'GREP_MATCH_FIRST: %s\n' "$first_match"
  printf 'GREP_MULTILINE_MATCHES: %s\n' "$multi_matches"
}

run_precision() {
  # 2^53 + 1 = 9007199254740993 exceeds 53-bit IEEE 754 mantissa
  awk 'BEGIN {
    id = "9007199254740993"
    printf "ORIGINAL: %s\n", id
    num = id + 0
    printf "AWK_FLOAT_ROUNDED: %.0f\n", num
    # Compare the numeric value: POSIX compares a string constant as a
    # string, so (id == 9007199254740992) is 0 in gawk, mawk and BusyBox awk.
    printf "COLLISION_DETECTED: %d\n", (num == 9007199254740992)
  }'
}

run_trailing() {
  tmp_count_naive=$(mktemp)
  tmp_count_safe=$(mktemp)

  # Text stream with 3 records, but final line lacks terminating newline
  printf 'rec1\nrec2\nrec3' | {
    count=0
    while read -r _line; do
      count=$((count + 1))
    done
    printf '%s\n' "$count" >"$tmp_count_naive"
  }

  printf 'rec1\nrec2\nrec3' | {
    count=0
    while IFS= read -r line || [ -n "$line" ]; do
      count=$((count + 1))
    done
    printf '%s\n' "$count" >"$tmp_count_safe"
  }

  naive_count=$(cat "$tmp_count_naive")
  safe_count=$(cat "$tmp_count_safe")

  rm -f "$tmp_count_naive" "$tmp_count_safe"

  printf 'NAIVE_RECORDS_READ: %s\n' "$naive_count"
  printf 'SAFE_RECORDS_READ: %s\n' "$safe_count"
}

case "$mode" in
  csv)
    run_csv
    ;;
  json)
    run_json
    ;;
  precision)
    run_precision
    ;;
  trailing)
    run_trailing
    ;;
  all)
    printf '=== DEMO 1: CSV RFC 4180 DELIMITER AND MULTILINE FAILURE ===\n'
    run_csv
    printf '\n=== DEMO 2: JSON HIERARCHY AND MULTILINE REGEX FAILURE ===\n'
    run_json
    printf '\n=== DEMO 3: AWK IEEE 754 FLOAT 64-BIT INTEGER PRECISION TRUNCATION ===\n'
    run_precision
    printf '\n=== DEMO 4: POSIX READ INCOMPLETE FINAL LINE SILENT DROP ===\n'
    run_trailing
    ;;
  *)
    printf 'Unknown mode: %s\n' "$mode" >&2
    exit 1
    ;;
esac
