#!/bin/sh
# typed_report.sh FILE: print the three most frequent keys of a CSV with columns id,key,val.
# The path travels in the environment and the types are declared, so no shell value is spliced
# into SQL and a late bad value fails the run instead of silently changing a column type.
set -eu
[ "$#" -eq 1 ] || {
  echo "usage: typed_report.sh FILE" >&2
  exit 2
}
# Pin the format: agent mode would replace -csv rendering when an agent variable is set.
DUCKDB_AGENT_MODE=0
export DUCKDB_AGENT_MODE
DUCK_FILE=$1
export DUCK_FILE
exec "${DUCKDB:-duckdb}" -csv -c "
  SELECT key, count(*) AS n, sum(val) AS s
  FROM read_csv(getenv('DUCK_FILE'), header = true,
                columns = {'id': 'BIGINT', 'key': 'VARCHAR', 'val': 'BIGINT'})
  GROUP BY key ORDER BY n DESC, key LIMIT 3"
