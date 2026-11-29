#!/usr/bin/env bats
# Tests for triage.sh and lag.sh. The shell under test never changes which awk, sort, uniq,
# comm, tr or gzip runs, so utility behavior is asserted per awk implementation (lab_awk_flavor),
# not per shell family.

setup() {
  load ../lib/lab
  TRIAGE="$BATS_TEST_DIRNAME/triage.sh"
  LAG="$BATS_TEST_DIRNAME/lag.sh"
  TAB=$(printf '\t')
  export TMPDIR="$BATS_TEST_TMPDIR"
}

# access_log FILE: write a small Common Log Format file (status in field 9) and one malformed row.
access_log() {
  cat >"$1" <<'LOG'
1.1.1.1 - - [10/Oct/2000:13:55:36 -0700] "GET /a HTTP/1.0" 200 5
2.2.2.2 - - [10/Oct/2000:13:55:37 -0700] "GET /b HTTP/1.0" 500 5
1.1.1.1 - - [10/Oct/2000:13:56:00 -0700] "GET /a HTTP/1.0" 200 5
3.3.3.3 - - [10/Oct/2000:13:56:01 -0700] "GET /c HTTP/1.0" 404 5
4.4.4.4 - - [10/Oct/2000:13:56:02 -0700] "GET /d HTTP/1.0" 404 5
5.5.5.5 - - [10/Oct/2000:13:56:03 -0700] "GET /e HTTP/1.0" 200 5
bad line
LOG
}

# big_log: write big.log (100000 CLF rows, status in field 9) and expected (its status counts, ranked by
# count descending then status ascending), both computed by the generator, not by triage.sh.
big_log() {
  awk -v out="$BATS_TEST_TMPDIR/expected.unsorted" 'BEGIN {
    x = 1
    n = split("200 301 404 500 503 200 200 404", s, " ")
    for (i = 0; i < 100000; i++) {
      x = (x * 75 + 74) % 65537
      st = s[x % n + 1]
      c[st]++
      printf "10.0.0.%d - - [10/Oct/2000:13:55:36 +0000] \"GET /p HTTP/1.0\" %s 5\n", x % 250, st
    }
    for (k in c) printf "%d\t%s\n", c[k], k > out
  }' >"$BATS_TEST_TMPDIR/big.log"
  LC_ALL=C sort -t "$TAB" -k1,1nr -k2 "$BATS_TEST_TMPDIR/expected.unsorted" >"$BATS_TEST_TMPDIR/expected"
}

@test "top counts a field, ranks by count then value, and counts a missing field as the empty value" {
  access_log "$BATS_TEST_TMPDIR/a.log"
  run_lab "$TRIAGE" top 9 <"$BATS_TEST_TMPDIR/a.log"
  [ "$status" -eq 0 ]
  # 200 x3, 404 x2, then the count-1 ties in byte order: the empty value of "bad line" sorts before 500
  [ "$output" = "$(printf '3\t200\n2\t404\n1\t\n1\t500')" ]
}

@test "top N truncates the ranking" {
  access_log "$BATS_TEST_TMPDIR/a.log"
  run_lab "$TRIAGE" top 9 2 <"$BATS_TEST_TMPDIR/a.log"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '3\t200\n2\t404')" ]
}

@test "sort | uniq -c and the single-pass awk array give the generator's counts on 100000 rows" {
  big_log
  rows=$(wc -l <"$BATS_TEST_TMPDIR/big.log")
  [ "$rows" -eq 100000 ]
  # the expected ranking must have at least three distinct counts, or a wrong tie-break would pass
  cut -f1 "$BATS_TEST_TMPDIR/expected" >"$BATS_TEST_TMPDIR/counts"
  sort -u "$BATS_TEST_TMPDIR/counts" >"$BATS_TEST_TMPDIR/counts.u"
  distinct=$(wc -l <"$BATS_TEST_TMPDIR/counts.u")
  [ "$distinct" -ge 3 ]
  want=$(cat "$BATS_TEST_TMPDIR/expected")
  run_lab "$TRIAGE" top 9 <"$BATS_TEST_TMPDIR/big.log"
  [ "$status" -eq 0 ]
  [ "$output" = "$want" ]
  run_lab "$TRIAGE" top1 9 <"$BATS_TEST_TMPDIR/big.log"
  [ "$status" -eq 0 ]
  [ "$output" = "$want" ]
}

@test "uniq without the sort stage splits equal values into runs, which top avoids" {
  # The same data in arrival order: 200 404 200 404 200 gives five runs for uniq but two groups after sort.
  data=$(printf '200\n404\n200\n404\n200\n')
  printf '%s\n' "$data" >"$BATS_TEST_TMPDIR/runs.in"
  uniq -c <"$BATS_TEST_TMPDIR/runs.in" >"$BATS_TEST_TMPDIR/runs.out"
  runs=$(wc -l <"$BATS_TEST_TMPDIR/runs.out")
  [ "$runs" -eq 5 ]
  run_lab "$TRIAGE" top 1 <<<"$data"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '3\t200\n2\t404')" ]
}

@test "pctl is nearest rank on numeric order and skips non-numeric rows" {
  seq 1 20 >"$BATS_TEST_TMPDIR/n.txt"
  run_lab "$TRIAGE" pctl 50 1 <"$BATS_TEST_TMPDIR/n.txt"
  [ "$output" = 10 ]
  run_lab "$TRIAGE" pctl 95 1 <"$BATS_TEST_TMPDIR/n.txt"
  [ "$output" = 19 ]
  run_lab "$TRIAGE" pctl 99 1 <"$BATS_TEST_TMPDIR/n.txt"
  [ "$output" = 20 ]
  run_lab "$TRIAGE" pctl 100 1 <"$BATS_TEST_TMPDIR/n.txt"
  [ "$output" = 20 ]
  run_lab "$TRIAGE" pctl 1 1 <"$BATS_TEST_TMPDIR/n.txt"
  [ "$output" = 1 ]
  # numeric order of 2 9 10 100 puts the median at 9; a lexicographic sort (10 100 2 9) would give 100
  printf '9 x\n10 y\n100 z\n2 w\n- q\n- r\n' >"$BATS_TEST_TMPDIR/m.txt"
  run_lab "$TRIAGE" pctl 50 1 <"$BATS_TEST_TMPDIR/m.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'skipped=2\n9')" ]
}

@test "pctl on an input with no numeric rows fails instead of printing a number" {
  printf '%s\n' - - >"$BATS_TEST_TMPDIR/none.txt"
  run_lab "$TRIAGE" pctl 50 1 <"$BATS_TEST_TMPDIR/none.txt"
  [ "$status" -eq 3 ]
}

@test "CLF timestamps do not sort chronologically as strings, and clf-iso fixes that" {
  cat >"$BATS_TEST_TMPDIR/t.log" <<'LOG'
1.1.1.1 - - [31/Dec/2000:23:59:59 +0000] "GET /a HTTP/1.0" 200 1
1.1.1.1 - - [01/Jan/2001:00:00:01 +0000] "GET /b HTTP/1.0" 200 1
1.1.1.1 - - [10/Oct/2000:13:55:36 +0000] "GET /c HTTP/1.0" 500 1
LOG
  # chronological order is c, a, b; sorting the raw timestamp field gives b, c, a
  LC_ALL=C sort -k4,4 "$BATS_TEST_TMPDIR/t.log" >"$BATS_TEST_TMPDIR/naive.sorted"
  naive=$(awk '{ printf "%s ", $7 }' "$BATS_TEST_TMPDIR/naive.sorted")
  [ "$naive" = "/b /c /a " ]
  run_lab "$TRIAGE" clf-iso <"$BATS_TEST_TMPDIR/t.log"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" >"$BATS_TEST_TMPDIR/fixed.in"
  LC_ALL=C sort "$BATS_TEST_TMPDIR/fixed.in" >"$BATS_TEST_TMPDIR/fixed.sorted"
  fixed=$(awk '{ printf "%s ", $8 }' "$BATS_TEST_TMPDIR/fixed.sorted")
  [ "$fixed" = "/c /a /b " ]
  second=$(sed -n '2p' "$BATS_TEST_TMPDIR/fixed.in")
  [ "${second%% *}" = 2001-01-01T00:00:01 ]
}

@test "clf-iso skips a malformed timestamp and says how many" {
  printf '1.1.1.1 - - [10/Foo/2000:13:55:36 +0000] "GET /a HTTP/1.0" 200 1\nnot a log line\n' >"$BATS_TEST_TMPDIR/b.log"
  run_lab "$TRIAGE" clf-iso <"$BATS_TEST_TMPDIR/b.log"
  [ "$status" -eq 0 ]
  [ "$output" = skipped=2 ]
}

@test "missing lists the ids of A absent from B, sorted and unique, in byte order" {
  printf 'b2\nZ9\na1\nb2\nc3\n' >"$BATS_TEST_TMPDIR/a.ids"
  printf 'c3\nd4\nb2\n' >"$BATS_TEST_TMPDIR/b.ids"
  run_lab "$TRIAGE" missing "$BATS_TEST_TMPDIR/a.ids" "$BATS_TEST_TMPDIR/b.ids"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'Z9\na1')" ]
  run_lab "$TRIAGE" missing "$BATS_TEST_TMPDIR/b.ids" "$BATS_TEST_TMPDIR/a.ids"
  [ "$output" = d4 ]
}

@test "safe turns escape, bell and carriage return into question marks, and a plain cat does not" {
  printf 'ok\033]0;pwned\007\033[2Jx\rfake\n' >"$BATS_TEST_TMPDIR/hostile.log"
  # the raw bytes really contain ESC (octal 033) and CR (015), so the filter has work to do
  od -An -c "$BATS_TEST_TMPDIR/hostile.log" >"$BATS_TEST_TMPDIR/hostile.od"
  grep -q 033 "$BATS_TEST_TMPDIR/hostile.od"
  grep -q '\\r' "$BATS_TEST_TMPDIR/hostile.od"
  run_lab "$TRIAGE" safe <"$BATS_TEST_TMPDIR/hostile.log"
  [ "$status" -eq 0 ]
  [ "$output" = 'ok?]0;pwned??[2Jx?fake' ]
}

@test "safe keeps tab and newline and printable ASCII, and maps a UTF-8 byte pair to two question marks" {
  printf 'a\tb\nc \303\251\n' >"$BATS_TEST_TMPDIR/u.log"
  run_lab "$TRIAGE" safe <"$BATS_TEST_TMPDIR/u.log"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'a\tb\nc ??')" ]
}

@test "cat-all reads plain and gzip files, keeps going after a corrupt member, and reports failure" {
  printf 'plain-1\nplain-2\n' >"$BATS_TEST_TMPDIR/p.log"
  printf 'zipped-1\nzipped-2\n' | gzip -c >"$BATS_TEST_TMPDIR/z.log.gz"
  # a file that starts with the gzip magic bytes but is not a gzip stream
  printf '\037\213not-a-gzip-stream\n' >"$BATS_TEST_TMPDIR/bad.gz"
  run_lab "$TRIAGE" cat-all "$BATS_TEST_TMPDIR/p.log" "$BATS_TEST_TMPDIR/z.log.gz"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'plain-1\nplain-2\nzipped-1\nzipped-2')" ]
  run_lab "$TRIAGE" cat-all "$BATS_TEST_TMPDIR/z.log.gz" "$BATS_TEST_TMPDIR/bad.gz" "$BATS_TEST_TMPDIR/p.log"
  [ "$status" -eq 1 ]
  [[ $output == *zipped-1* ]]
  [[ $output == *plain-2* ]]
}

@test "cat-all fails on a file that does not exist but still prints the others" {
  printf 'plain-1\n' >"$BATS_TEST_TMPDIR/p.log"
  run_lab "$TRIAGE" cat-all "$BATS_TEST_TMPDIR/missing.log" "$BATS_TEST_TMPDIR/p.log"
  [ "$status" -eq 1 ]
  [[ $output == *plain-1* ]]
}

@test "bad usage exits 2 with a usage line" {
  run_lab "$TRIAGE" nosuchmode
  [ "$status" -eq 2 ]
  [[ $output == usage:* ]]
  run_lab "$TRIAGE" top abc
  [ "$status" -eq 2 ]
  run_lab "$TRIAGE" top 9 x
  [ "$status" -eq 2 ]
  run_lab "$TRIAGE" pctl 0 1
  [ "$status" -eq 2 ]
  run_lab "$TRIAGE" pctl 101 1
  [ "$status" -eq 2 ]
  run_lab "$TRIAGE" missing onlyone
  [ "$status" -eq 2 ]
}

@test "an awk stage block-buffers a pipe unless it flushes, per implementation" {
  local cmd flavor plain seen=0
  local -a words
  lab_awks >"$BATS_TEST_TMPDIR/awks"
  while IFS= read -r cmd; do
    seen=$((seen + 1))
    read -r -a words <<<"$cmd"
    flavor=$(lab_awk_flavor "${words[@]}")
    run_lab "$LAG" plain "${words[@]}"
    [ "$status" -eq 0 ]
    plain=$output
    case $flavor in
      # stdio full buffering on a pipe: the line leaves awk only when the producer's 3 s of life end
      gawk | mawk | onetrue) [ "$plain" -ge 3 ] ;;
      # BusyBox awk calls fflush() after every print and printf (editors/awk.c)
      busybox) [ "$plain" -le 1 ] ;;
      *) false ;;
    esac
    run_lab "$LAG" fflush "${words[@]}"
    [ "$status" -eq 0 ]
    case $flavor in
      # mawk block-buffers stdin on a pipe as well, so the record is not read until the producer
      # exits and fflush() has nothing to flush; only -W interactive helps (mawk(1), Debian mawk 1.3.4)
      mawk) [ "$output" -ge 3 ] ;;
      *) [ "$output" -le 1 ] ;;
    esac
  done <"$BATS_TEST_TMPDIR/awks"
  [ "$seen" -ge 1 ]
}

@test "lag.sh rejects an unknown mode" {
  run_lab "$LAG" sometimes awk
  [ "$status" -eq 2 ]
  [[ $output == *"unknown mode"* ]]
}
