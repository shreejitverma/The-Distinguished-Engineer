#!/bin/sh
# job_probe.sh OUTFILE [EXIT_STATUS]
# The program a launchd job runs in the lab: record the execution context the job sees, then exit.
# The report is written to OUTFILE.tmp and renamed, so a reader never sees a partial file.
out=$1
status=${2:-0}
pid=$$
pgid=$(ps -o pgid= -p "$pid" | tr -d " ")
ppid=$(ps -o ppid= -p "$pid" | tr -d " ")
stdin_bytes=$(cat | wc -c | tr -d " ")
cwd=$(pwd -P)
mask=$(umask)
names=$(env | awk -F= '/^[A-Za-z_][A-Za-z0-9_]*=/ { print $1 }' | sort | tr '\n' ' ')
if [ "$pgid" = "$pid" ]; then leader=yes; else leader=no; fi
{
  printf 'argc=%s\n' "$#"
  printf 'argv0=%s\n' "$0"
  printf 'pid=%s\n' "$pid"
  printf 'ppid=%s\n' "$ppid"
  printf 'pgid=%s\n' "$pgid"
  printf 'group_leader=%s\n' "$leader"
  printf 'cwd=%s\n' "$cwd"
  printf 'umask=%s\n' "$mask"
  printf 'path=%s\n' "$PATH"
  printf 'home=%s\n' "${HOME-UNSET}"
  printf 'user=%s\n' "${USER-UNSET}"
  printf 'shell=%s\n' "${SHELL-UNSET}"
  printf 'term=%s\n' "${TERM-UNSET}"
  printf 'stdin_bytes=%s\n' "$stdin_bytes"
  printf 'env_names=%s\n' "$names"
} >"$out.tmp"
mv "$out.tmp" "$out"
exit "$status"
