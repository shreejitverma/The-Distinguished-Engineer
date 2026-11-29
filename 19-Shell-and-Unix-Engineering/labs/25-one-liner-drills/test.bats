#!/usr/bin/env bats
# Tests for drills.sh: each @test attacks one drill with the input an interviewer would use.

setup() {
  load ../lib/lab
  DRILLS="$BATS_TEST_DIRNAME/drills.sh"
  IN="$BATS_TEST_TMPDIR/in"
  lab_shell_words
  AWKS=$(lab_awks)
}

# each_awk MODE [ARG...] < "$IN": run drills.sh under every installed awk; print one "AWK => line1,line2,..," row per awk.
# The caller checks every row, so one disagreeing awk fails the test.
each_awk() {
  local a out
  while IFS= read -r a; do
    out=$(AWK="$a" "${LAB_SHELL_WORDS[@]}" "$DRILLS" "$@" <"$IN") || return 1
    printf '%s => %s,\n' "$a" "${out//$'\n'/,}"
  done <<<"$AWKS"
}

# every_row_ends_with SUFFIX: every line of $output ends with SUFFIX, and there is at least one line.
every_row_ends_with() {
  local line n=0
  while IFS= read -r line; do
    [[ $line == *"$1" ]] || return 1
    n=$((n + 1))
  done <<<"$output"
  [ "$n" -ge 1 ]
}

# make_tree DIR: files f1..f7 of 10..70 bytes plus "x total" of 5 bytes (8 files, so xargs -n 3 makes 3 batches).
make_tree() {
  local i j
  mkdir -p "$1"
  for i in 1 2 3 4 5 6 7; do
    : >"$1/f$i"
    for ((j = 0; j < i; j++)); do
      printf '%s' xxxxxxxxxx >>"$1/f$i"
    done
  done
  printf '%s' xxxxx >"$1/x total"
}

@test "wordfreq folds case, drops punctuation and breaks ties by word" {
  printf 'The cat; the dog. THE cat a!\n' >"$IN"
  run_lab "$DRILLS" wordfreq 3 <"$IN"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  [ "${lines[0]}" = "3 the" ]
  [ "${lines[1]}" = "2 cat" ]
  [ "${lines[2]}" = "1 a" ]
}

@test "wordfreq does not count the empty word a leading delimiter creates" {
  printf ', the the\n' >"$IN"
  run_lab "$DRILLS" wordfreq 5 <"$IN"
  [ "$status" -eq 0 ]
  [ "$output" = "2 the" ]
}

@test "a count that is not digits is rejected instead of spliced into the sed script" {
  run_lab "$DRILLS" nth '1;s/a/b/' </dev/null
  [ "$status" -eq 2 ]
  [[ $output == *"need a count"* ]]
}

@test "uniq -c pads its count, so a pipeline must strip it before comparing" {
  printf 'a\na\nb\n' >"$IN"
  run_lab "$DRILLS" uniq-raw <"$IN"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" != "2 a" ]
  [[ ${lines[0]} =~ ^\ +2\ a$ ]]
  [[ ${lines[1]} =~ ^\ +1\ b$ ]]
}

@test "sort -rn reverses the whole-line tie break, sort -k1,1nr does not" {
  printf '2 a\n2 b\n1 c\n' >"$IN"
  run_lab "$DRILLS" tie-rn <"$IN"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '2 b\n2 a\n1 c')" ]
  run_lab "$DRILLS" tie-key <"$IN"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '2 a\n2 b\n1 c')" ]
}

@test "sort runs in byte order under the pinned C locale" {
  printf 'b\nA\na\nB\n' >"$IN"
  run_lab "$DRILLS" sort-plain <"$IN"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'A\nB\na\nb')" ]
}

@test "dedupe keeps first-occurrence order under every awk, unlike sort -u" {
  printf 'b\na\nb\nc\na\n' >"$IN"
  run each_awk dedupe
  [ "$status" -eq 0 ]
  every_row_ends_with " => b,a,c,"
  run sort -u "$IN"
  [ "$output" = "$(printf 'a\nb\nc')" ]
}

@test "sumlast prints 0 for empty input only because of the + 0" {
  printf 'x 1\ny 2\nz 39\n' >"$IN"
  run each_awk sumlast
  [ "$status" -eq 0 ]
  every_row_ends_with " => 42,"
  : >"$IN"
  run each_awk sumlast
  every_row_ends_with " => 0,"
  run each_awk sumlast-naive
  every_row_ends_with " => ,"
}

@test "reverse with POSIX sed matches tail -r where tail -r exists" {
  printf 'a\nb\nc\n' >"$IN"
  run_lab "$DRILLS" reverse <"$IN"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'c\nb\na')" ]
  local i
  for i in {1..50}; do echo "line $i"; done >"$IN"
  run_lab "$DRILLS" reverse <"$IN"
  local sed_out=$output
  [ "${lines[0]}" = "line 50" ]
  [ "${lines[49]}" = "line 1" ]
  run_lab "$DRILLS" tail-r <"$IN"
  if [ "$status" -eq 0 ]; then
    [ "$output" = "$sed_out" ]
  else
    [[ $output != *"line 50"* ]]
  fi
}

@test "joincsv joins every line with commas and no trailing comma" {
  printf 'a\nb\nc\n' >"$IN"
  run_lab "$DRILLS" joincsv <"$IN"
  [ "$status" -eq 0 ]
  [ "$output" = "a,b,c" ]
}

@test "NR == FNR silently drops everything when the first file is empty, FILENAME == ARGV[1] does not" {
  : >"$BATS_TEST_TMPDIR/list"
  printf 'a\nb\nc\n' >"$IN"
  local a n=0
  while IFS= read -r a; do
    AWK="$a" run_lab "$DRILLS" exclude-naive "$BATS_TEST_TMPDIR/list" "$IN"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    AWK="$a" run_lab "$DRILLS" exclude "$BATS_TEST_TMPDIR/list" "$IN"
    [ "$status" -eq 0 ]
    [ "$output" = "$(printf 'a\nb\nc')" ]
    n=$((n + 1))
  done <<<"$AWKS"
  [ "$n" -ge 1 ]
}

@test "exclude removes the listed keys and keeps the rest in input order" {
  printf 'b\n' >"$BATS_TEST_TMPDIR/list"
  printf 'a\nb\nc\n' >"$IN"
  local a n=0
  while IFS= read -r a; do
    AWK="$a" run_lab "$DRILLS" exclude "$BATS_TEST_TMPDIR/list" "$IN"
    [ "$status" -eq 0 ]
    [ "$output" = "$(printf 'a\nc')" ]
    AWK="$a" run_lab "$DRILLS" exclude-naive "$BATS_TEST_TMPDIR/list" "$IN"
    [ "$output" = "$(printf 'a\nc')" ]
    n=$((n + 1))
  done <<<"$AWKS"
  [ "$n" -ge 1 ]
}

@test "groupsum totals per key and sorts because for-in order is unspecified" {
  printf 'x,1\ny,2\nx,3\n' >"$IN"
  run each_awk groupsum
  [ "$status" -eq 0 ]
  every_row_ends_with " => x,4,y,2,"
}

@test "transpose pivots a table and sizes the output by the widest row" {
  printf '1 2 3\n4 5 6\n' >"$IN"
  run each_awk transpose
  [ "$status" -eq 0 ]
  every_row_ends_with " => 1 4,2 5,3 6,"
  printf '1 2 3\n4 5\n' >"$IN"
  run each_awk transpose
  every_row_ends_with " => 1 4,2 5,3,"
}

@test "xargs batching makes one total line per batch and they outrank every file" {
  make_tree "$BATS_TEST_TMPDIR/tree"
  run_lab "$DRILLS" bigfiles-naive "$BATS_TEST_TMPDIR/tree" 100
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 11 ]
  local totals
  totals=$(printf '%s\n' "$output" | grep -c '^[0-9][0-9]* total$') || true
  [ "$totals" -eq 3 ]
  [[ ${lines[0]} =~ ^[0-9]+\ total$ ]]
  [[ ${lines[1]} =~ ^[0-9]+\ total$ ]]
}

@test "deleting total lines by anchored pattern keeps a file whose name ends in total" {
  make_tree "$BATS_TEST_TMPDIR/tree"
  run_lab "$DRILLS" bigfiles "$BATS_TEST_TMPDIR/tree" 100
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 8 ]
  [ "${lines[0]}" = "70 ./f7" ]
  [ "${lines[1]}" = "60 ./f6" ]
  [ "${lines[7]}" = "5 ./x total" ]
  run_lab "$DRILLS" bigfiles "$BATS_TEST_TMPDIR/tree" 3
  [ "$output" = "$(printf '70 ./f7\n60 ./f6\n50 ./f5')" ]
}

@test "grep '[f]oo' does not match its own command line in a ps listing" {
  printf '501 100 app foo\n501 102 grep [f]oo\n' >"$IN"
  run_lab "$DRILLS" psgrep <"$IN"
  [ "$status" -eq 0 ]
  [ "$output" = "501 100 app foo" ]
  printf '501 100 app foo\n501 101 grep foo\n' >"$IN"
  run_lab_c 'grep foo' <"$IN"
  [ "${#lines[@]}" -eq 2 ]
}

@test "rename-ext handles spaces, a leading dash and a dangling symlink" {
  local d=$BATS_TEST_TMPDIR/ren
  mkdir -p "$d"
  : >"$d/a b.txt"
  : >"$d/-n.txt"
  : >"$d/c.txt"
  : >"$d/keep.md"
  ln -s missing-target "$d/dang.txt"
  run_lab "$DRILLS" rename-ext "$d" txt md
  [ "$status" -eq 0 ]
  run env LC_ALL=C ls -A "$d"
  [ "$output" = "$(printf -- '-n.md\na b.md\nc.md\ndang.md\nkeep.md')" ]
  [ -L "$d/dang.md" ]
}

@test "rename-ext with no match leaves the directory empty, except native zsh aborts" {
  local d=$BATS_TEST_TMPDIR/empty
  mkdir -p "$d"
  run_lab "$DRILLS" rename-ext "$d" txt md
  case $(lab_shell_family) in
    zsh)
      [ "$status" -eq 1 ]
      [[ $output == *"no matches found"* ]]
      ;;
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      [ "$status" -eq 0 ]
      [ -z "$output" ]
      ;;
    *) false ;;
  esac
  run env LC_ALL=C ls -A "$d"
  [ -z "$output" ]
}

@test "a loop at the end of a pipeline loses its counter unless the shell runs it in the current environment" {
  run_lab "$DRILLS" count-pipe
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | dash | yash | busybox | zsh-sh | mksh | posh) [ "$output" = 0 ] ;;
    zsh | ksh93) [ "$output" = 3 ] ;;
    *) false ;;
  esac
}

@test "redirecting the loop from a file keeps the counter in every shell" {
  printf 'a\nb\nc\n' >"$IN"
  run_lab "$DRILLS" count-redirect "$IN"
  [ "$status" -eq 0 ]
  [ "$output" = 3 ]
}

@test "sed and tail slices: nth line, last, all but last, all but first" {
  printf 'a\nb\nc\n' >"$IN"
  run_lab "$DRILLS" nth 2 <"$IN"
  [ "$output" = b ]
  run_lab "$DRILLS" last <"$IN"
  [ "$output" = c ]
  run_lab "$DRILLS" butlast <"$IN"
  [ "$output" = "$(printf 'a\nb')" ]
  run_lab "$DRILLS" butfirst <"$IN"
  [ "$output" = "$(printf 'b\nc')" ]
}

@test "head -n -1 either drops the last line or is rejected, never prints data and fails" {
  printf 'a\nb\nc\n' >"$IN"
  run_lab "$DRILLS" head-neg <"$IN"
  if [ "$status" -eq 0 ]; then
    [ "$output" = "$(printf 'a\nb')" ]
  else
    [[ $output != a* ]]
  fi
}

@test "cut -d' ' keeps empty fields where awk collapses the blanks" {
  printf 'a  b   c\n' >"$IN"
  run_lab "$DRILLS" cut2 <"$IN"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run each_awk awk2
  [ "$status" -eq 0 ]
  every_row_ends_with " => b,"
}

@test "head closes the pipe and the producer dies before it finishes" {
  run_lab "$DRILLS" early-exit "$BATS_TEST_TMPDIR/marker"
  [ "$status" -eq 0 ]
  [ "$output" = 1 ]
  [ ! -e "$BATS_TEST_TMPDIR/marker" ]
}

@test "xargs -r runs nothing on empty input and runs once on real input" {
  : >"$IN"
  run_lab "$DRILLS" xargs-r <"$IN"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  printf 'x\ny\n' >"$IN"
  run_lab "$DRILLS" xargs-r <"$IN"
  [ "$output" = "ran x y" ]
}
