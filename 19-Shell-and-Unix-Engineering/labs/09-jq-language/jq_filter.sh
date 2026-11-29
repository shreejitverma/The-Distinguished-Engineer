#!/bin/sh
# jq_filter.sh - filter and extract structured fields safely from JSON input
# Demonstrates generator streaming, variable binding, alternative operators,
# and safe parameter injection using jq.

set -eu

if [ "$#" -lt 2 ]; then
  printf 'Usage: %s <min_severity> <environment> [json_file]\n' "$0" >&2
  exit 2
fi

min_sev="$1"
target_env="$2"
input_file="${3:--}"

# Use --arg for safe lexical string binding without shell interpolation hazards.
# Filter unrolls items with .events[], guards against missing fields with //,
# and outputs TSV formatted records.
jq -r \
  --arg sev "$min_sev" \
  --arg env "$target_env" '
  .events[]
  | select(.env == $env and (.severity >= ($sev | tonumber)))
  | [
      .id,
      .env,
      (.service // "unknown"),
      .severity,
      ((.tags // []) | join(","))
    ]
  | @tsv
' "$input_file"
