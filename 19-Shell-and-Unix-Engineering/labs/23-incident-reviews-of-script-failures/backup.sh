#!/bin/sh
# Demonstrates a shell failure that can hide an unusable backup, alongside the GitLab.com review.
# usage: backup.sh unsafe OUT          pipeline into gzip; the pipeline status is gzip's
#        backup.sh safe OUT            dump, check, compress, test, rename, then write a heartbeat
#        backup.sh check OUT MAX_AGE   fail unless OUT.ok holds a time at most MAX_AGE seconds old
# DUMPER names the command that writes the dump to stdout. NOW overrides the clock (epoch seconds).
mode=${1:-}
out=${2:-}
[ -n "$out" ] || {
  echo "usage: backup.sh unsafe|safe OUT | check OUT MAX_AGE" >&2
  exit 2
}

# date +%s is POSIX.1-2024 (strftime %s, marked CX); older systems may lack it.
now() {
  if [ -n "${NOW:-}" ]; then
    echo "$NOW"
  else
    date +%s
  fi
}

fail() {
  echo "backup: $*" >&2
  exit 1
}

# Lab timestamps and durations are canonical nonnegative decimal integers of at most 10 digits.
valid_seconds() {
  case $1 in
    '' | *[!0123456789]* | 0?* | ???????????*) return 1 ;;
    *) return 0 ;;
  esac
}

case $mode in
  unsafe)
    : "${DUMPER:?DUMPER must name the dump command}"
    "$DUMPER" | gzip -c >"$out"
    ;;
  safe)
    : "${DUMPER:?DUMPER must name the dump command}"
    trap 'rm -f -- "$out.raw" "$out.tmp"' 0
    "$DUMPER" >"$out.raw" || fail "dump command failed"
    [ -s "$out.raw" ] || fail "dump is empty"
    gzip -c "$out.raw" >"$out.tmp" || fail "gzip failed"
    gzip -t "$out.tmp" || fail "compressed file does not verify"
    stamp=$(now) || fail "cannot read clock"
    valid_seconds "$stamp" || fail "invalid clock value"
    mv "$out.tmp" "$out" || fail "rename failed"
    printf '%s\n' "$stamp" >"$out.ok"
    ;;
  check)
    max=${3:?usage: backup.sh check OUT MAX_AGE}
    [ -f "$out.ok" ] || fail "no success marker for $out"
    IFS= read -r then_ <"$out.ok" || fail "cannot read success marker"
    current=$(now) || fail "cannot read clock"
    valid_seconds "$then_" || fail "invalid success marker"
    valid_seconds "$current" || fail "invalid clock value"
    valid_seconds "$max" || fail "invalid maximum age"
    [ "$current" -ge "$then_" ] || fail "success marker is in the future"
    age=$((current - then_))
    [ "$age" -le "$max" ] || fail "last success is $age seconds old, limit is $max"
    ;;
  *)
    echo "usage: backup.sh unsafe|safe OUT | check OUT MAX_AGE" >&2
    exit 2
    ;;
esac
