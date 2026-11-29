#!/usr/bin/env bats
# Tests for lab 16-big-data-pipelines: pipe capacity and backpressure, sort|uniq against one awk pass,
# an external merge sort built from split and sort -m, xargs batching, tee fan-out, comm, and early exit.

setup() {
  load ../lib/lab
  DIR=$BATS_TEST_DIRNAME
  PIPECAP=$BATS_TEST_TMPDIR/pipecap
}

# build_pipecap: compile the pipe probe with the toolchain's C compiler; a missing compiler fails the test.
build_pipecap() {
  "${CC:-cc}" -Wall -Wextra -Werror -o "$PIPECAP" "$DIR/pipecap.c"
}

# assert_no_workdir: chunk-sort must remove its work directory on every exit path.
assert_no_workdir() {
  local leftover
  leftover=$(ls -d "$BATS_TEST_TMPDIR"/chunks.* 2>/dev/null) || true
  [ -z "$leftover" ]
}

# make_corpus FILE: 30000 words cycling through 7 names; beta..zeta occur 4286 times, alpha and eta 4285.
make_corpus() {
  awk 'BEGIN {
    split("alpha beta gamma delta epsilon zeta eta", w, " ")
    for (n = 1; n <= 30000; n++) printf "%s%s", w[n % 7 + 1], (n % 10 == 0 ? "\n" : " ")
  }' >"$1"
}

# make_numbers FILE COUNT: COUNT lines of 5-digit numbers from a small linear congruential generator.
make_numbers() {
  awk -v n="$2" 'BEGIN { x = 12345; for (i = 0; i < n; i++) { x = (x * 75 + 74) % 65537; printf "%05d\n", x } }' >"$1"
}

@test "an empty pipe accepts the same byte count whatever the write size, and it equals F_GETPIPE_SZ where Linux has it" {
  build_pipecap
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '"$1" fill "$2"' x "$PIPECAP" 1
  [ "$status" -eq 0 ]
  one=$output
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '"$1" fill "$2"' x "$PIPECAP" 4096
  [ "$status" -eq 0 ]
  [ "$output" = "$one" ]
  [ "$one" -ge 16384 ]
  [ "$one" -le 1048576 ]
  [ $((one % 4096)) -eq 0 ]
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '"$1" getsz' x "$PIPECAP"
  [ "$status" -eq 0 ]
  if [ "$output" != "n/a" ]; then
    [ "$output" = "$one" ]
  fi
}

@test "a producer of 1 MiB blocks on a full pipe until the consumer reads: the pipe is a bounded buffer" {
  marker=$BATS_TEST_TMPDIR/producer-done
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '
    marker=$1
    { dd if=/dev/zero bs=1024 count=1024 2>/dev/null; : >"$marker"; } \
      | { /bin/sleep 1; if [ -e "$marker" ]; then echo early; else echo blocked; fi; wc -c; }
  ' x "$marker"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = blocked ]
  [ $((lines[1])) -eq 1048576 ]
  [ -e "$marker" ]
}

@test "the sort|uniq -c pipeline ranks a known three-word input" {
  printf 'b a b\nc b a\n' >"$BATS_TEST_TMPDIR/tiny.txt"
  run_lab "$DIR/wordfreq-pipe.sh" "$BATS_TEST_TMPDIR/tiny.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '3 b\n2 a\n1 c')" ]
}

@test "the pipeline and the one-pass awk agree on 30000 words and match the generator's exact counts" {
  make_corpus "$BATS_TEST_TMPDIR/corpus.txt"
  expected=$(printf '4286 beta\n4286 delta\n4286 epsilon\n4286 gamma\n4286 zeta\n4285 alpha\n4285 eta')
  run_lab "$DIR/wordfreq-pipe.sh" "$BATS_TEST_TMPDIR/corpus.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "$expected" ]
  run_lab "$DIR/wordfreq-awk.sh" "$BATS_TEST_TMPDIR/corpus.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "$expected" ]
}

@test "wordfreq scripts reject a missing operand" {
  run_lab "$DIR/wordfreq-pipe.sh"
  [ "$status" -eq 2 ]
  run_lab "$DIR/wordfreq-awk.sh"
  [ "$status" -eq 2 ]
}

@test "chunk-sort splits 5000 lines into 5 chunks and the merge equals one global sort" {
  make_numbers "$BATS_TEST_TMPDIR/in.txt" 5000
  run_lab "$DIR/chunk-sort.sh" "$BATS_TEST_TMPDIR/in.txt" "$BATS_TEST_TMPDIR/out.txt" 1000 "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = "chunks=5" ]
  LC_ALL=C sort "$BATS_TEST_TMPDIR/in.txt" >"$BATS_TEST_TMPDIR/want.txt"
  cmp "$BATS_TEST_TMPDIR/want.txt" "$BATS_TEST_TMPDIR/out.txt"
  LC_ALL=C sort -c "$BATS_TEST_TMPDIR/out.txt"
  count=$(wc -l <"$BATS_TEST_TMPDIR/out.txt")
  [ $((count)) -eq 5000 ]
  # the script removes its work directory
  assert_no_workdir
}

@test "chunk-sort puts the one leftover line of 5001 into a sixth chunk" {
  make_numbers "$BATS_TEST_TMPDIR/in.txt" 5001
  run_lab "$DIR/chunk-sort.sh" "$BATS_TEST_TMPDIR/in.txt" "$BATS_TEST_TMPDIR/out.txt" 1000 "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = "chunks=6" ]
  LC_ALL=C sort -c "$BATS_TEST_TMPDIR/out.txt"
  count=$(wc -l <"$BATS_TEST_TMPDIR/out.txt")
  [ $((count)) -eq 5001 ]
}

@test "sorted chunks concatenated without the merge step are not sorted" {
  make_numbers "$BATS_TEST_TMPDIR/in.txt" 5000
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '
    export LC_ALL=C
    cd "$1" || exit 1
    split -l 1000 in.txt part.
    for p in part.??; do sort "$p" >"$p.s"; done
    cat part.??.s >cat.txt
    if sort -c cat.txt 2>/dev/null; then echo sorted; else echo unsorted; fi
    sort -m part.??.s >merged.txt
    if sort -c merged.txt; then echo merged-sorted; fi
  ' x "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = unsorted ]
  [ "${lines[1]}" = merged-sorted ]
}

@test "chunk-sort fails loudly and leaves no output when one chunk sort fails" {
  make_numbers "$BATS_TEST_TMPDIR/in.txt" 3000
  : >"$BATS_TEST_TMPDIR/out.txt"
  export CHUNK_SORT=false
  run_lab "$DIR/chunk-sort.sh" "$BATS_TEST_TMPDIR/in.txt" "$BATS_TEST_TMPDIR/out.txt" 1000 "$BATS_TEST_TMPDIR"
  [ "$status" -eq 1 ]
  [ ! -e "$BATS_TEST_TMPDIR/out.txt" ]
  assert_no_workdir
}

@test "xargs -n batches 1050 arguments into 10 command lines of 100 and one of 50" {
  run_lab "$DIR/xargs-batch.sh" batches 1050 100
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 11 ]
  for i in 0 1 2 3 4 5 6 7 8 9; do
    [ "${lines[$i]}" = 100 ]
  done
  [ "${lines[10]}" = 50 ]
}

@test "xargs -n 1 costs one exec per argument" {
  run_lab "$DIR/xargs-batch.sh" batches 20 1
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 20 ]
}

@test "xargs splits on blanks by default and keeps 'a b' whole only with -0" {
  run_lab "$DIR/xargs-batch.sh" words
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '<a>\n<b>\n<c>')" ]
  run_lab "$DIR/xargs-batch.sh" nul
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '<a b>\n<c>')" ]
}

@test "xargs on empty input runs the utility once in GNU and BusyBox, never in BSD, and never with -r" {
  gnu_like=0
  if xargs --version >/dev/null 2>&1; then
    gnu_like=1
  else
    xargs_path=$(command -v xargs)
    real=$(readlink -f "$xargs_path" 2>/dev/null) || real=$xargs_path
    if [ "${real##*/}" = busybox ]; then
      gnu_like=1
    fi
  fi
  run_lab "$DIR/xargs-batch.sh" empty
  [ "$status" -eq 0 ]
  if [ "$gnu_like" -eq 1 ]; then
    [ "$output" = ran ]
  else
    [ -z "$output" ]
  fi
  run_lab "$DIR/xargs-batch.sh" empty-r
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "xargs reports a failing utility as 123 in GNU xargs and as a value from 1 to 125 elsewhere" {
  run_lab "$DIR/xargs-batch.sh" fail
  [ "$status" -eq 0 ]
  code=${output#status=}
  if xargs --version >/dev/null 2>&1; then
    [ "$code" -eq 123 ]
  else
    [ "$code" -ge 1 ]
    [ "$code" -le 125 ]
  fi
}

@test "xargs-batch rejects an unknown mode" {
  run_lab "$DIR/xargs-batch.sh" bogus
  [ "$status" -eq 2 ]
}

@test "tee to a FIFO gives a second consumer the whole stream in one pass" {
  awk 'BEGIN { for (i = 1; i <= 100000; i++) print "line " i }' >"$BATS_TEST_TMPDIR/in.txt"
  bytes=$(wc -c <"$BATS_TEST_TMPDIR/in.txt")
  run_lab "$DIR/fanout.sh" "$BATS_TEST_TMPDIR" <"$BATS_TEST_TMPDIR/in.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "lines=100000 bytes=$((bytes))" ]
}

@test "comm after sort -u and an awk hash agree on the intersection" {
  printf 'pear\napple\nfig\napple\n' >"$BATS_TEST_TMPDIR/a.txt"
  printf 'fig\nbanana\napple\n' >"$BATS_TEST_TMPDIR/b.txt"
  run_lab "$DIR/intersect.sh" merge "$BATS_TEST_TMPDIR/a.txt" "$BATS_TEST_TMPDIR/b.txt" "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'apple\nfig')" ]
  run_lab "$DIR/intersect.sh" hash "$BATS_TEST_TMPDIR/a.txt" "$BATS_TEST_TMPDIR/b.txt" "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'apple\nfig')" ]
}

@test "comm on unsorted input silently misses the intersection that the sorted path finds" {
  printf 'pear\napple\nfig\napple\n' >"$BATS_TEST_TMPDIR/a.txt"
  printf 'fig\nbanana\napple\n' >"$BATS_TEST_TMPDIR/b.txt"
  run_lab "$DIR/intersect.sh" naive "$BATS_TEST_TMPDIR/a.txt" "$BATS_TEST_TMPDIR/b.txt" "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "intersect.sh rejects an unknown mode" {
  run_lab "$DIR/intersect.sh" bogus a b "$BATS_TEST_TMPDIR"
  [ "$status" -eq 2 ]
}

@test "sort spills to a temporary directory when its buffer is smaller than the input (GNU), and still sorts elsewhere" {
  awk 'BEGIN { for (i = 1; i <= 200000; i++) printf "w%d\n", (i * 7919) % 1000 }' >"$BATS_TEST_TMPDIR/in.txt"
  sort_version=$(sort --version 2>&1) || true
  if [[ "$sort_version" == *"GNU coreutils"* ]]; then
    # shellcheck disable=SC2016 # the expansions belong to the shell under test
    run_lab_c 'LC_ALL=C sort -S 1k -T "$1/no-such-dir" "$1/in.txt" 2>&1 >/dev/null' x "$BATS_TEST_TMPDIR"
    [ "$status" -eq 2 ]
    [[ "$output" == *"cannot create temporary file"* ]]
    # shellcheck disable=SC2016 # the expansions belong to the shell under test
    run_lab_c 'LC_ALL=C sort -S 64M -T "$1/no-such-dir" "$1/in.txt" | wc -l' x "$BATS_TEST_TMPDIR"
    [ "$status" -eq 0 ]
    [ $((output)) -eq 200000 ]
  else
    mkdir "$BATS_TEST_TMPDIR/tmp"
    # shellcheck disable=SC2016 # the expansions belong to the shell under test
    run_lab_c 'LC_ALL=C sort -T "$1/tmp" "$1/in.txt" | sort -c && echo sorted' x "$BATS_TEST_TMPDIR"
    [ "$status" -eq 0 ]
    [ "$output" = sorted ]
  fi
}

@test "a producer stopped by head dies of SIGPIPE and pipefail reports it, in the status each shell family uses" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '(set -o pipefail) 2>/dev/null'
  have_pipefail=$status
  run_lab "$DIR/sigpipe-status.sh" "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "${lines[2]}" = producer=killed ]
  if [ "$have_pipefail" -ne 0 ]; then
    [ "${lines[0]}" = status=0 ]
    [ "${lines[1]}" = pipefail=no ]
  else
    [ "${lines[1]}" = pipefail=yes ]
    case $(lab_shell_family) in
      bash | zsh | zsh-sh | mksh | busybox | dash | posh)
        [ "${lines[0]}" = status=141 ]
        ;;
      yash)
        [ "${lines[0]}" = status=397 ]
        ;;
      ksh93)
        case $(lab_shell_version) in
          # ksh93u+m joins stages with sockets: dd dies of SIGPIPE (269) or fails on ECONNRESET (1).
          *93u+m*) [ "${lines[0]}" = status=269 ] || [ "${lines[0]}" = status=1 ] ;;
          *) [ "${lines[0]}" = status=13 ] ;;
        esac
        ;;
      *)
        false
        ;;
    esac
  fi
}
