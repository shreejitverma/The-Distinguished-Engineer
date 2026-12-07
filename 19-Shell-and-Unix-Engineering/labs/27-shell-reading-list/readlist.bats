#!/usr/bin/env bats
# Tests for readlist.sh and the shipped reading-list.tsv.
# The reading list is data; these tests prove the data is well formed, the order is the one the
# note promises, and the awk and shell behavior the checker relies on (tab handling, empty fields).

setup() {
  load ../lib/lab
  READLIST="$BATS_TEST_DIRNAME/readlist.sh"
  LIST="$BATS_TEST_DIRNAME/reading-list.tsv"
  TAB=$(printf '\t')
}

# bad_list FILE: one row of every defect class lint names (line 1 is good).
bad_list() {
  {
    printf '0\t30\tpaper\tA\ta1\n'
    printf '0\t30\tpaper\tA\n'
    printf '0\t\tpaper\tA\ta3\n'
    printf 'x\t30\tpaper\tA\ta4\n'
    printf '0\t0\tpaper\tA\ta5\n'
    printf '0\t30\tblog\tA\ta6\n'
    printf '0\t30\tpaper\tA\ta1\n'
    printf '0\t30\tpaper\tA\t\n'
  } >"$1"
}

# small_list FILE: four valid rows in an order that is not reading order.
small_list() {
  {
    printf '2\t90\tmanual\tX\tx1\n'
    printf '0\t30\tpaper\tY\ty1\n'
    printf '1\t15\tstandard\tZ\tz1\n'
    printf '0\t45\tpaper\tW\tw1\n'
  } >"$1"
}

# fake_vault DIR: Alpha once, Beta twice (in two folders), no Gamma.
fake_vault() {
  mkdir -p "$1/a" "$1/b"
  : >"$1/a/Alpha.md"
  : >"$1/a/Beta.md"
  : >"$1/b/Beta.md"
}

# stems_list FILE: rows that name Alpha (twice), Beta, and Gamma.
stems_list() {
  {
    printf '0\t30\tpaper\tAlpha\ts1\n'
    printf '0\t30\tpaper\tBeta\ts2\n'
    printf '0\t30\tpaper\tGamma\ts3\n'
    printf '0\t30\tpaper\tAlpha\ts4\n'
  } >"$1"
}

# awk_wrappers: write one single-word wrapper script per awk installed here and print its path.
awk_wrappers() {
  local n=0 a w awks
  awks=$(lab_awks) || return
  [ -n "$awks" ] || return 1
  while IFS= read -r a; do
    n=$((n + 1))
    w="$BATS_TEST_TMPDIR/awk-$n"
    printf '#!/bin/sh\nexec %s "$@"\n' "$a" >"$w"
    chmod +x "$w"
    printf '%s\n' "$w"
  done <<<"$awks"
}

# snapshot: run every mode once under the shell under test and collect status and output in SNAP.
snapshot() {
  SNAP=""
  run_lab "$READLIST" lint "$BAD"
  SNAP="${SNAP}[$status]$output"
  run_lab "$READLIST" order "$SMALL"
  SNAP="${SNAP}[$status]$output"
  run_lab "$READLIST" hours "$SMALL"
  SNAP="${SNAP}[$status]$output"
  run_lab "$READLIST" stems "$STEMS" "$VAULT"
  SNAP="${SNAP}[$status]$output"
}

@test "the shipped reading list lints clean and the row count is independent of awk" {
  run_lab "$READLIST" lint "$LIST"
  [ "$status" -eq 0 ]
  rows=$(wc -l <"$LIST")
  [ "$output" = "ok: $((rows + 0)) rows" ]
}

@test "lint names every defect class with its line number" {
  bad_list "$BATS_TEST_TMPDIR/bad.tsv"
  run_lab "$READLIST" lint "$BATS_TEST_TMPDIR/bad.tsv"
  [ "$status" -eq 1 ]
  expected=$(
    printf '%s\n' \
      'line 2: expected 5 fields, got 4' \
      'line 3: field 2 is empty' \
      'line 4: stage must be one digit, got x' \
      'line 5: minutes must be a positive integer, got 0' \
      'line 6: unknown kind blog' \
      'line 7: duplicate source a1 (first on line 1)' \
      'line 8: field 5 is empty'
  )
  [ "$output" = "$expected" ]
}

@test "lint rejects a non-ASCII byte and a carriage return" {
  {
    printf '0\t30\tpaper\tcaf\303\251\ta1\n'
    printf '0\t30\tpaper\tB\ta2\r\n'
    printf '0\t30\tpaper\tC\ta3\n'
  } >"$BATS_TEST_TMPDIR/bytes.tsv"
  run_lab "$READLIST" lint "$BATS_TEST_TMPDIR/bytes.tsv"
  [ "$status" -eq 1 ]
  expected=$(printf '%s\n' 'line 1: non-printable or non-ASCII byte' 'line 2: non-printable or non-ASCII byte')
  [ "$output" = "$expected" ]
}

@test "lint reports an empty file as having no rows" {
  : >"$BATS_TEST_TMPDIR/empty.tsv"
  run_lab "$READLIST" lint "$BATS_TEST_TMPDIR/empty.tsv"
  [ "$status" -eq 1 ]
  [ "$output" = "no rows" ]
}

@test "order sorts by stage and keeps file order inside a stage" {
  small_list "$BATS_TEST_TMPDIR/small.tsv"
  run_lab "$READLIST" order "$BATS_TEST_TMPDIR/small.tsv"
  [ "$status" -eq 0 ]
  expected=$(printf '0\tY\n0\tW\n1\tZ\n2\tX')
  [ "$output" = "$expected" ]
}

@test "order and hours refuse an invalid list instead of printing a partial answer" {
  bad_list "$BATS_TEST_TMPDIR/bad.tsv"
  run_lab "$READLIST" order "$BATS_TEST_TMPDIR/bad.tsv"
  [ "$status" -eq 1 ]
  [[ $output == *"line 2: expected 5 fields, got 4"* ]]
  run_lab "$READLIST" hours "$BATS_TEST_TMPDIR/bad.tsv"
  [ "$status" -eq 1 ]
  [[ $output == *"line 3: field 2 is empty"* ]]
}

@test "hours totals the minutes per stage and in all" {
  small_list "$BATS_TEST_TMPDIR/small.tsv"
  run_lab "$READLIST" hours "$BATS_TEST_TMPDIR/small.tsv"
  [ "$status" -eq 0 ]
  expected=$(printf '%s\n' 'stage 0: 75 min' 'stage 1: 15 min' 'stage 2: 90 min' 'total: 180 min (3 h 0 min)')
  [ "$output" = "$expected" ]
}

@test "the shipped list totals the same minutes whether summed by awk or by the shell" {
  sum=0
  while IFS="$TAB" read -r _ minutes _; do
    sum=$((sum + minutes))
  done <"$LIST"
  run_lab "$READLIST" hours "$LIST"
  [ "$status" -eq 0 ]
  [[ $output == *"total: $sum min ("* ]]
}

@test "the shipped list covers stages 0 to 6 and order never moves backwards" {
  run_lab "$READLIST" order "$LIST"
  [ "$status" -eq 0 ]
  prev=0
  seen=""
  count=0
  while IFS="$TAB" read -r stage _; do
    [ "$stage" -ge "$prev" ]
    prev=$stage
    case " $seen " in
      *" $stage "*) ;;
      *) seen="$seen $stage" ;;
    esac
    count=$((count + 1))
  done <<<"$output"
  [ "$seen" = " 0 1 2 3 4 5 6" ]
  rows=$(wc -l <"$LIST")
  [ "$count" -eq "$((rows + 0))" ]
}

@test "stems reports a missing stem and an ambiguous stem and exits 1" {
  fake_vault "$BATS_TEST_TMPDIR/vault"
  stems_list "$BATS_TEST_TMPDIR/stems.tsv"
  run_lab "$READLIST" stems "$BATS_TEST_TMPDIR/stems.tsv" "$BATS_TEST_TMPDIR/vault"
  [ "$status" -eq 1 ]
  expected=$(printf '%s\n' 'ambiguous: Beta' 'missing: Gamma')
  [ "$output" = "$expected" ]
}

@test "stems passes when every stem resolves to exactly one note, counting distinct stems" {
  fake_vault "$BATS_TEST_TMPDIR/vault"
  rm "$BATS_TEST_TMPDIR/vault/b/Beta.md"
  {
    printf '0\t30\tpaper\tAlpha\ts1\n'
    printf '0\t30\tpaper\tBeta\ts2\n'
    printf '0\t30\tpaper\tAlpha\ts4\n'
  } >"$BATS_TEST_TMPDIR/stems.tsv"
  run_lab "$READLIST" stems "$BATS_TEST_TMPDIR/stems.tsv" "$BATS_TEST_TMPDIR/vault"
  [ "$status" -eq 0 ]
  [ "$output" = "ok: 2 stems resolve" ]
}

@test "usage mistakes exit 2 and say what is wrong" {
  run_lab "$READLIST"
  [ "$status" -eq 2 ]
  [[ $output == "usage: readlist.sh"* ]]
  run_lab "$READLIST" frobnicate "$LIST"
  [ "$status" -eq 2 ]
  run_lab "$READLIST" lint
  [ "$status" -eq 2 ]
  run_lab "$READLIST" lint "$BATS_TEST_TMPDIR/no-such-file.tsv"
  [ "$status" -eq 2 ]
  [[ $output == *"no such file"* ]]
  fake_vault "$BATS_TEST_TMPDIR/vault"
  run_lab "$READLIST" stems "$LIST" "$BATS_TEST_TMPDIR/not-a-directory"
  [ "$status" -eq 2 ]
  [[ $output == *"not a directory"* ]]
}

@test "every awk installed here gives byte-identical answers for every mode" {
  BAD="$BATS_TEST_TMPDIR/bad.tsv"
  SMALL="$BATS_TEST_TMPDIR/small.tsv"
  STEMS="$BATS_TEST_TMPDIR/stems.tsv"
  VAULT="$BATS_TEST_TMPDIR/vault"
  bad_list "$BAD"
  small_list "$SMALL"
  stems_list "$STEMS"
  fake_vault "$VAULT"
  snapshot
  baseline=$SNAP
  [ -n "$baseline" ]
  count=0
  wrappers=$(awk_wrappers)
  while IFS= read -r wrapper; do
    count=$((count + 1))
    READLIST_AWK="$wrapper" snapshot
    [ "$SNAP" = "$baseline" ]
  done <<<"$wrappers"
  [ "$count" -ge 1 ]
}

@test "a missing awk is a failure, never an empty success" {
  READLIST_AWK="$BATS_TEST_TMPDIR/no-such-awk" run_lab "$READLIST" lint "$LIST"
  [ "$status" -ne 0 ]
  [[ $output != *"ok:"* ]]
  READLIST_AWK="$BATS_TEST_TMPDIR/no-such-awk" run_lab "$READLIST" hours "$LIST"
  [ "$status" -ne 0 ]
  [[ $output != *"total:"* ]]
}

@test "reading a tab-separated row with the shell drops an empty field but a colon keeps it" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'tab=$(printf "\t"); printf "a\t\tc\n" | { IFS=$tab read -r x y z; printf "<%s><%s><%s>\n" "$x" "$y" "$z"; }'
  [ "$status" -eq 0 ]
  [ "$output" = "<a><c><>" ]
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'printf "a::c\n" | { IFS=: read -r x y z; printf "<%s><%s><%s>\n" "$x" "$y" "$z"; }'
  [ "$status" -eq 0 ]
  [ "$output" = "<a><><c>" ]
}

@test "awk with a tab field separator keeps the empty field the shell read dropped" {
  count=0
  wrappers=$(awk_wrappers)
  while IFS= read -r wrapper; do
    count=$((count + 1))
    fields=$(printf 'a\t\tc\n' | "$wrapper" -F '\t' '{ print NF }')
    [ "$fields" = 3 ]
  done <<<"$wrappers"
  [ "$count" -ge 1 ]
}
