#!/bin/sh
# hold_lock.sh MODE DB MS: open DB (MODE rw or ro) and keep it open for MS milliseconds.
set -eu
[ "$#" -eq 3 ] || {
  echo "usage: hold_lock.sh rw|ro DB MS" >&2
  exit 2
}
DUCKDB_AGENT_MODE=0
export DUCKDB_AGENT_MODE
case $1 in
  rw) exec "${DUCKDB:-duckdb}" "$2" -c "SELECT sleep_ms($3)" >/dev/null ;;
  ro) exec "${DUCKDB:-duckdb}" -readonly "$2" -c "SELECT sleep_ms($3)" >/dev/null ;;
  *)
    echo "mode must be rw or ro" >&2
    exit 2
    ;;
esac
