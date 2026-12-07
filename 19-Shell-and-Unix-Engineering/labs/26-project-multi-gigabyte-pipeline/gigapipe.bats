#!/usr/bin/env bats
# Tests for gigapipe.sh, the lab for "Project: A Multi-Gigabyte Pipeline".
# The data is small; the properties under test (accounting, determinism across shard counts and
# sort buffers, atomic publication, resume) do not depend on size.

setup() {
  load ../lib/lab
  GIGA=$BATS_TEST_DIRNAME/gigapipe.sh
  MKDATA=$BATS_TEST_DIRNAME/mkdata.sh
  T=$BATS_TEST_TMPDIR
}

# t1_input FILE: 14 records with 3 rejects, 1 exact duplicate, 1 conflicting id, ids that look
# numeric, bytes above 2^31, mixed-case users, a CRLF line, and no newline after the last record.
t1_input() {
  {
    printf 'a1\t2026-11-01\talice\t100\n'
    printf 'a1\t2026-11-01\talice\t100\n'
    printf 'b2\t2026-11-01\tBob\t3000000000\n'
    printf 'b3\t2026-11-01\tBob\t3000000000\n'
    printf 'c4\t2026-11-02\talice\t5\n'
    printf 'c4\t2026-11-03\talice\t7\n'
    printf '007\t2026-11-02\tzed\t1\n'
    printf '7\t2026-11-02\tzed\t2\n'
    printf '1e3\t2026-11-02\tzed\t4\n'
    printf '1000\t2026-11-02\tzed\t8\n'
    printf 'bad\t2026-11-01\talice\n'
    printf 'd5\t2026-13x01\talice\t1\n'
    printf 'e6\t2026-11-01\talice\t12\r\n'
    printf 'f7\t2026-11-04\tcarol\t9'
  } >"$1"
}

T1_DAILY_USER=$(printf '2026-11-01\tBob\t2\t6000000000\n2026-11-01\talice\t1\t100\n2026-11-02\talice\t1\t5\n2026-11-02\tzed\t4\t15\n2026-11-04\tcarol\t1\t9')
T1_DAILY=$(printf '2026-11-01\t2\t3\t6000000100\n2026-11-02\t2\t5\t20\n2026-11-04\t1\t1\t9')

# manifest_value DIR KEY: print the value of KEY in DIR/MANIFEST.
manifest_value() {
  awk -F= -v key="$2" '($1 "") == key { sub(/^[^=]*=/, ""); print }' "$1/MANIFEST"
}

# file_is FILE EXPECTED: the file holds exactly EXPECTED (trailing newline aside).
file_is() {
  got=$(cat "$1")
  [ "$got" = "$2" ]
}

# mv_is DIR KEY VALUE: the MANIFEST in DIR has KEY=VALUE.
mv_is() {
  got=$(manifest_value "$1" "$2")
  [ "$got" = "$3" ]
}

# awk_each: AWK_CMDS gets one entry per installed awk ("busybox awk" has a space in it).
awk_each() {
  awk_list=$(lab_awks)
  mapfile -t AWK_CMDS <<<"$awk_list"
  [ "${#AWK_CMDS[@]}" -ge 1 ]
}

# has TEXT: the output of the last run contains TEXT.
has() {
  case $output in
    *"$1"*) return 0 ;;
    *) return 1 ;;
  esac
}

@test "mkdata prints the same deterministic records under every awk" {
  expected=$(printf 'e00000001\t2026-11-03\tu13\t54670\ne00000002\t2026-11-05\tu26\t9348\ne00000003\t2026-11-02\tu02\t64017')
  run_lab "$MKDATA" 3
  [ "$status" -eq 0 ]
  [ "$output" = "$expected" ]
  awk_each
  for cmd in "${AWK_CMDS[@]}"; do
    read -r -a words <<<"$cmd"
    got=$("${words[@]}" -v n=3 -v first=1 'BEGIN {
      for (i = first; i < first + n; i++)
        printf "e%08d\t2026-11-%02d\tu%02d\t%d\n", i, (i * 7) % 5 + 1, (i * 13) % 37, (i * 2654435) % 99991 + 1
    }')
    [ "$got" = "$expected" ]
  done
}

@test "accounting: every input record lands in exactly one class and the output is exact" {
  t1_input "$T/in.tsv"
  run_lab "$GIGA" run -s 3 -j 2 -r 10 -o "$T/out" "$T/in.tsv"
  [ "$status" -eq 0 ]
  file_is "$T/out/daily_user.tsv" "$T1_DAILY_USER"
  file_is "$T/out/daily.tsv" "$T1_DAILY"
  mv_is "$T/out" records_in 14
  mv_is "$T/out" rejected 3
  mv_is "$T/out" valid 11
  mv_is "$T/out" duplicates 1
  mv_is "$T/out" conflicts 1
  mv_is "$T/out" kept 9
  mv_is "$T/out" bytes 6000000129
  reasons=$(awk -F'\t' '{ printf "%s:%s ", $2, $3 }' "$T/out/rejected.tsv")
  [ "$reasons" = "11:fields 12:day 13:bytes " ]
  expected=$(printf 'c4\t2026-11-03\talice\t7')
  file_is "$T/out/conflicts.tsv" "$expected"
  run_lab "$GIGA" verify "$T/out"
  [ "$status" -eq 0 ]
}

@test "ids that look numeric stay distinct: 007 and 7, 1e3 and 1000 are four records" {
  t1_input "$T/in.tsv"
  run_lab "$GIGA" run -r 10 -o "$T/out" "$T/in.tsv"
  [ "$status" -eq 0 ]
  # all four survive: zed has count 4 and bytes 1 + 2 + 4 + 8
  pattern=$(printf '^2026-11-02\tzed\t4\t15$')
  grep -q "$pattern" "$T/out/daily_user.tsv"
}

@test "awk compares numeric-looking strings as numbers unless one side is forced to a string" {
  awk_each
  for cmd in "${AWK_CMDS[@]}"; do
    read -r -a words <<<"$cmd"
    # shellcheck disable=SC2016 # the awk program, not this shell, expands $1
    naive=$(printf '1e3\n1000\n' | "${words[@]}" 'NR == 1 { p = $1 } NR == 2 { print ($1 == p) }')
    # shellcheck disable=SC2016 # the awk program, not this shell, expands $1
    forced=$(printf '1e3\n1000\n' | "${words[@]}" 'NR == 1 { p = $1 "" } NR == 2 { print (($1 "") == p) }')
    [ "$naive" = 1 ]
    [ "$forced" = 0 ]
  done
}

@test "the result does not depend on shard count, job count, or sort buffer, and matches an in-memory oracle" {
  "$MKDATA" 3000 >"$T/in.tsv"
  "$MKDATA" 500 >>"$T/in.tsv"
  run_lab "$GIGA" run -s 1 -j 1 -o "$T/o1" "$T/in.tsv"
  [ "$status" -eq 0 ]
  export GP_SORT_BUFFER=64K
  run_lab "$GIGA" run -s 5 -j 3 -o "$T/o5" "$T/in.tsv"
  [ "$status" -eq 0 ]
  unset GP_SORT_BUFFER
  run_lab "$GIGA" run -s 7 -j 7 -o "$T/o7" "$T/in.tsv"
  [ "$status" -eq 0 ]
  mv_is "$T/o1" duplicates 500
  mv_is "$T/o1" kept 3000
  cmp "$T/o1/daily_user.tsv" "$T/o5/daily_user.tsv"
  cmp "$T/o1/daily_user.tsv" "$T/o7/daily_user.tsv"
  cmp "$T/o1/MANIFEST" "$T/o5/MANIFEST"
  cmp "$T/o1/MANIFEST" "$T/o7/MANIFEST"
  # the oracle keeps every id in memory, which is exactly what the pipeline must not do
  LC_ALL=C awk -F'\t' '!seen[$1]++ { k = $2 "\t" $3; c[k]++; b[k] += $4 } END { for (k in c) printf "%s\t%d\t%d\n", k, c[k], b[k] }' "$T/in.tsv" >"$T/oracle.raw"
  LC_ALL=C sort "$T/oracle.raw" >"$T/oracle.tsv"
  cmp "$T/oracle.tsv" "$T/o1/daily_user.tsv"
}

@test "the same input gives the same output under every installed awk" {
  t1_input "$T/in.tsv"
  mkdir "$T/bin"
  awk_each
  seen=0
  for cmd in "${AWK_CMDS[@]}"; do
    seen=$((seen + 1))
    rm -f "$T/bin/awk"
    if [ "$cmd" != awk ]; then
      printf '#!/bin/sh\nexec %s "$@"\n' "$cmd" >"$T/bin/awk"
      chmod +x "$T/bin/awk"
    fi
    PATH=$T/bin:$PATH run_lab "$GIGA" run -s 3 -r 10 -o "$T/out.$seen" "$T/in.tsv"
    [ "$status" -eq 0 ]
    file_is "$T/out.$seen/daily_user.tsv" "$T1_DAILY_USER"
    file_is "$T/out.$seen/daily.tsv" "$T1_DAILY"
  done
}

@test "a plain file without a final newline does not glue to the next input, and .gz inputs are read" {
  printf 'a1\t2026-11-01\tu\t1\na2\t2026-11-01\tu\t2' >"$T/A.tsv"
  printf 'b1\t2026-11-01\tu\t4\nb2\t2026-11-02\tu\t8\n' | gzip -c >"$T/B.tsv.gz"
  run_lab "$GIGA" run -o "$T/out" "$T/A.tsv" "$T/B.tsv.gz"
  [ "$status" -eq 0 ]
  mv_is "$T/out" records_in 4
  mv_is "$T/out" rejected 0
  expected=$(printf '2026-11-01\tu\t3\t7\n2026-11-02\tu\t1\t8')
  file_is "$T/out/daily_user.tsv" "$expected"
}

@test "a truncated gzip input fails the run, although the plain pipeline reports success" {
  "$MKDATA" 3000 >"$T/full.tsv"
  gzip -c "$T/full.tsv" >"$T/full.tsv.gz"
  size=$(wc -c <"$T/full.tsv.gz")
  dd if="$T/full.tsv.gz" of="$T/cut.tsv.gz" bs=$((size / 2)) count=1 2>/dev/null
  # control: without pipefail the shell reports the status of wc, so the damage is invisible;
  # how much of the stream gzip delivers before it fails differs by implementation, so only
  # "fewer than all 3000 lines" is asserted
  # shellcheck disable=SC2016 # $1 belongs to the shell under test
  run_lab_c 'gzip -dc "$1" 2>/dev/null | wc -l' sh "$T/cut.tsv.gz"
  [ "$status" -eq 0 ]
  nlines=$((output + 0))
  [ "$nlines" -lt 3000 ]
  run_lab "$GIGA" run -o "$T/out" "$T/cut.tsv.gz"
  [ "$status" -eq 2 ]
  has "cannot decompress"
  [ ! -e "$T/out" ]
  [ ! -e "$T/out.lock" ]
}

@test "too many rejects stop the run before the expensive stages, and a looser limit resumes from the scan" {
  t1_input "$T/in.tsv"
  run_lab "$GIGA" run -r 2 -o "$T/out" "$T/in.tsv"
  [ "$status" -eq 4 ]
  has "3 rejected records exceed -r 2"
  [ ! -e "$T/out" ]
  [ -f "$T/out.work/scan.done" ]
  [ ! -e "$T/out.work/done.0" ]
  run_lab "$GIGA" run -r 3 -o "$T/out" "$T/in.tsv"
  [ "$status" -eq 0 ]
  has "scan cached"
  mv_is "$T/out" kept 9
  [ ! -e "$T/out.work" ]
}

@test "a failed shard leaves no output, finished shards are kept, and a rerun does only the missing work" {
  "$MKDATA" 2000 >"$T/in.tsv"
  GP_FAULT_SHARD=2 run_lab "$GIGA" run -s 4 -j 4 -o "$T/out" "$T/in.tsv"
  [ "$status" -eq 2 ]
  [ ! -e "$T/out" ]
  [ -f "$T/out.work/done.0" ]
  [ -f "$T/out.work/done.1" ]
  [ ! -e "$T/out.work/done.2" ]
  [ -f "$T/out.work/done.3" ]
  run_lab "$GIGA" run -s 4 -j 4 -o "$T/out" "$T/in.tsv"
  [ "$status" -eq 0 ]
  has "shard 0 cached"
  has "shard 1 cached"
  has "shard 3 cached"
  has "shard 2 done"
  run_lab "$GIGA" run -s 4 -j 4 -o "$T/clean" "$T/in.tsv"
  [ "$status" -eq 0 ]
  cmp "$T/out/daily_user.tsv" "$T/clean/daily_user.tsv"
  cmp "$T/out/MANIFEST" "$T/clean/MANIFEST"
}

@test "a work directory is never reused for different inputs or a different shard count" {
  "$MKDATA" 500 >"$T/in.tsv"
  GP_FAULT_SHARD=1 run_lab "$GIGA" run -s 2 -j 1 -o "$T/out" "$T/in.tsv"
  [ "$status" -eq 2 ]
  "$MKDATA" 1 501 >>"$T/in.tsv"
  run_lab "$GIGA" run -s 2 -j 1 -o "$T/out" "$T/in.tsv"
  [ "$status" -eq 1 ]
  has "different job"
  [ -f "$T/out.work/done.0" ]
  run_lab "$GIGA" run -s 3 -j 1 -o "$T/out" "$T/in.tsv"
  [ "$status" -eq 1 ]
  has "different job"
}

@test "a live lock refuses a second run; a dead pid's lock is taken over; a finished run leaves none" {
  "$MKDATA" 100 >"$T/in.tsv"
  mkdir "$T/out.lock"
  printf '%s\n' "$$" >"$T/out.lock/pid"
  run_lab "$GIGA" run -o "$T/out" "$T/in.tsv"
  [ "$status" -eq 1 ]
  has "holds"
  [ -f "$T/out.lock/pid" ]
  file_is "$T/out.lock/pid" "$$"
  [ ! -e "$T/out.work" ]
  /bin/sleep 0 &
  dead=$!
  wait "$dead"
  printf '%s\n' "$dead" >"$T/out.lock/pid"
  run_lab "$GIGA" run -o "$T/out" "$T/in.tsv"
  [ "$status" -eq 0 ]
  has "stale lock of pid $dead"
  [ ! -e "$T/out.lock" ]
}

@test "an existing output directory is refused and left untouched" {
  mkdir "$T/out"
  : >"$T/out/keep"
  "$MKDATA" 10 >"$T/in.tsv"
  run_lab "$GIGA" run -o "$T/out" "$T/in.tsv"
  [ "$status" -eq 1 ]
  has "already exists"
  [ -f "$T/out/keep" ]
  [ ! -e "$T/out.work" ]
  [ ! -e "$T/out.lock" ]
}

@test "verify recounts the data, so a forged checksum or an edited MANIFEST is still caught" {
  t1_input "$T/in.tsv"
  run_lab "$GIGA" run -r 10 -o "$T/out" "$T/in.tsv"
  [ "$status" -eq 0 ]
  run_lab "$GIGA" verify "$T/out"
  [ "$status" -eq 0 ]
  cp -R "$T/out" "$T/bad1"
  printf '2026-11-01\tzed\t1\t1\n' >>"$T/bad1/daily_user.tsv"
  run_lab "$GIGA" verify "$T/bad1"
  [ "$status" -eq 3 ]
  has "checksum mismatch: daily_user.tsv"
  cp -R "$T/out" "$T/bad2"
  awk '$0 ~ /^kept=/ { print "kept=10"; next } { print }' "$T/out/MANIFEST" >"$T/bad2/MANIFEST"
  run_lab "$GIGA" verify "$T/bad2"
  [ "$status" -eq 3 ]
  has "the MANIFEST says"
  run_lab "$GIGA" verify "$T/nowhere"
  [ "$status" -eq 1 ]
}

@test "a foreign locale cannot change the order: the script pins LC_ALL=C" {
  t1_input "$T/in.tsv"
  export LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8 LC_COLLATE=en_US.UTF-8
  run_lab "$GIGA" run -r 10 -o "$T/out" "$T/in.tsv"
  [ "$status" -eq 0 ]
  # in C order Bob (0x42) sorts before alice (0x61); en_US collation would put alice first
  file_is "$T/out/daily_user.tsv" "$T1_DAILY_USER"
}

@test "names with spaces and a leading dash work, with -- ending the options" {
  cd "$T"
  "$MKDATA" 50 >"-in put.tsv"
  run_lab "$GIGA" run -o -out -- "-in put.tsv"
  [ "$status" -eq 0 ]
  [ -f "$T/-out/MANIFEST" ]
  mv_is ./-out kept 50
}

@test "usage errors exit 1 and create nothing" {
  "$MKDATA" 5 >"$T/in.tsv"
  for args in "" "run" "run -o $T/o" "run -s 0 -o $T/o $T/in.tsv" "run -s 65 -o $T/o $T/in.tsv" "run -j x -o $T/o $T/in.tsv" "run -r -1 -o $T/o $T/in.tsv" "run -o $T/o $T/missing.tsv" "verify" "frobnicate"; do
    # shellcheck disable=SC2086,SC2248 # the words of args are the arguments under test
    run_lab "$GIGA" $args
    [ "$status" -eq 1 ]
  done
  [ ! -e "$T/o" ]
  [ ! -e "$T/o.work" ]
  [ ! -e "$T/o.lock" ]
}
