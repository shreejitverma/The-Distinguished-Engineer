#!/usr/bin/env bats
# Tests for the upstream-contribution toolkit: bisect-run.sh, ddmin.sh, regress-check.sh,
# msglint.sh, diffcheck.sh, and the toy tool history built by mkhistory.sh.

setup() {
  load ../lib/lab
  D=$BATS_TEST_DIRNAME
  export TMPDIR=$BATS_TEST_TMPDIR
  H=$BATS_TEST_TMPDIR/hist
  TAB=$(printf '\t')
}

# last_line: set LAST to the last line of $output.
last_line() {
  LAST=${lines[${#lines[@]} - 1]}
}

# bisect_tests: set BTESTS to the number of bisect tests in the last line of $output.
bisect_tests() {
  last_line
  BTESTS=${LAST#tests: }
  BTESTS=${BTESTS%% *}
}

# rep N: print N letters x on one line.
rep() {
  awk -v n="$1" 'BEGIN { s = ""; for (i = 0; i < n; i++) s = s "x"; print s }'
}

# msg LINE...: write the commit message, one argument per line.
msg() {
  printf '%s\n' "$@" >"$BATS_TEST_TMPDIR/msg.txt"
}

# lint_expect EXPECTED_OUTPUT: msglint on the message must report exactly EXPECTED_OUTPUT and exit 1.
lint_expect() {
  run_lab "$D/msglint.sh" "$BATS_TEST_TMPDIR/msg.txt"
  [ "$status" -eq 1 ]
  [ "$output" = "$1" ]
}

# lint_clean: msglint on the message must accept it.
lint_clean() {
  run_lab "$D/msglint.sh" "$BATS_TEST_TMPDIR/msg.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "msglint: ok" ]
}

@test "a read-based tsvcol collapses consecutive tabs and an awk-based one keeps the empty field" {
  run_lab "$D/mkhistory.sh" "$H" 3 2
  [ "$status" -eq 0 ]
  printf 'a\t\tc\n' >"$BATS_TEST_TMPDIR/in.tsv"
  # v01 is the awk version: column 2 is empty, column 3 is c
  run_lab "$H/v01.sh" 2 <"$BATS_TEST_TMPDIR/in.tsv"
  [ "$status" -eq 0 ]
  [ "${#output}" -eq 0 ]
  run_lab "$H/v01.sh" 3 <"$BATS_TEST_TMPDIR/in.tsv"
  [ "$output" = c ]
  # v02 is the read version: the two tabs are one separator, so c moves to column 2
  run_lab "$H/v02.sh" 2 <"$BATS_TEST_TMPDIR/in.tsv"
  [ "$output" = c ]
  run_lab "$H/v02.sh" 3 <"$BATS_TEST_TMPDIR/in.tsv"
  [ "${#output}" -eq 0 ]
}

@test "the bisect probe exits 0 on a good version, 1 on a bad one and 125 when a version cannot run" {
  run_lab "$D/mkhistory.sh" "$H" 3 2
  run_lab "$D/probe-tsvcol.sh" "$H/v01.sh"
  [ "$status" -eq 0 ]
  run_lab "$D/probe-tsvcol.sh" "$H/v02.sh"
  [ "$status" -eq 1 ]
  run_lab "$D/probe-tsvcol.sh" "$H/no-such-version.sh"
  [ "$status" -eq 125 ]
  printf 'exit 3\n' >"$H/v03.sh"
  run_lab "$D/probe-tsvcol.sh" "$H/v03.sh"
  [ "$status" -eq 125 ]
}

@test "bisect-run finds the first bad version of 64 in at most six tests, at both edges too" {
  for bad in 2 41 64; do
    rm -rf "$H"
    run_lab "$D/mkhistory.sh" "$H" 64 "$bad"
    [ "$status" -eq 0 ]
    run_lab "$D/bisect-run.sh" "$D/probe-tsvcol.sh" "$H"
    [ "$status" -eq 0 ]
    want=$(printf 'first bad: v%02d.sh' "$bad")
    [[ $output == *"$want"* ]]
    bisect_tests
    [ "$BTESTS" -ge 1 ]
    [ "$BTESTS" -le 6 ]
  done
}

@test "bisect-run prints the exact search path for the bug in v41" {
  run_lab "$D/mkhistory.sh" "$H" 64 41
  run_lab "$D/bisect-run.sh" "$D/probe-tsvcol.sh" "$H"
  [ "$status" -eq 0 ]
  expected='endpoints
  v01.sh good (exit 0)
  v64.sh bad (exit 1)
search
  v32.sh good (exit 0)
  v48.sh bad (exit 1)
  v40.sh good (exit 0)
  v44.sh bad (exit 1)
  v42.sh bad (exit 1)
  v41.sh bad (exit 1)
first bad: v41.sh
tests: 6 bisect + 2 endpoint'
  [ "$output" = "$expected" ]
}

@test "bisect-run steps around a version that cannot be tested" {
  run_lab "$D/mkhistory.sh" "$H" 64 41
  printf 'exit 3\n' >"$H/v32.sh"
  run_lab "$D/bisect-run.sh" "$D/probe-tsvcol.sh" "$H"
  [ "$status" -eq 0 ]
  [[ $output == *"  v32.sh skip (exit 125)"* ]]
  [[ $output == *"first bad: v41.sh"* ]]
}

@test "bisect-run says so when the first bad version itself cannot be tested" {
  run_lab "$D/mkhistory.sh" "$H" 64 41
  printf 'exit 3\n' >"$H/v41.sh"
  run_lab "$D/bisect-run.sh" "$D/probe-tsvcol.sh" "$H"
  [ "$status" -eq 1 ]
  [[ $output == *"  v41.sh skip (exit 125)"* ]]
  [[ $output == *"first bad is one of 2 versions: v41.sh .. v42.sh"* ]]
  [[ $output != *"first bad: "* ]]
}

@test "a mistyped test command exits 127, counts as bad, and is caught by the endpoint check" {
  run_lab "$D/mkhistory.sh" "$H" 8 5
  run_lab "$D/bisect-run.sh" "$BATS_TEST_TMPDIR/no-such-probe.sh" "$H"
  [ "$status" -eq 2 ]
  [[ $output == *"error: oldest version v01.sh is not good (exit 127)"* ]]
  [[ $output != *"first bad"* ]]
}

@test "a test command without the execute bit exits 126 and is caught by the endpoint check" {
  run_lab "$D/mkhistory.sh" "$H" 8 5
  printf '#!/bin/sh\nexit 1\n' >"$BATS_TEST_TMPDIR/noexec.sh"
  chmod -x "$BATS_TEST_TMPDIR/noexec.sh"
  run_lab "$D/bisect-run.sh" "$BATS_TEST_TMPDIR/noexec.sh" "$H"
  [ "$status" -eq 2 ]
  [[ $output == *"error: oldest version v01.sh is not good (exit 126)"* ]]
}

@test "a test that never fails is rejected because the newest version is not bad" {
  run_lab "$D/mkhistory.sh" "$H" 8 5
  printf '#!/bin/sh\nexit 0\n' >"$BATS_TEST_TMPDIR/always-good.sh"
  chmod +x "$BATS_TEST_TMPDIR/always-good.sh"
  run_lab "$D/bisect-run.sh" "$BATS_TEST_TMPDIR/always-good.sh" "$H"
  [ "$status" -eq 2 ]
  [[ $output == *"error: newest version v08.sh is not bad (exit 0)"* ]]
}

@test "a test killed by a signal aborts the search with the shell's own signal status" {
  run_lab "$D/mkhistory.sh" "$H" 8 5
  # shellcheck disable=SC2016 # the $$ belongs to the generated script
  printf '#!/bin/sh\nkill -KILL $$\n' >"$BATS_TEST_TMPDIR/killme.sh"
  chmod +x "$BATS_TEST_TMPDIR/killme.sh"
  run_lab "$D/bisect-run.sh" "$BATS_TEST_TMPDIR/killme.sh" "$H"
  [ "$status" -eq 3 ]
  [[ $output != *"first bad"* ]]
  # the number is the shell's report of death by SIGKILL (9): 128 + 9, 256 + 9 in ksh93, 384 + 9 in yash
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | posh | mksh) want=137 ;;
    ksh93) want=265 ;;
    yash) want=393 ;;
    *) false ;;
  esac
  [[ $output == *"abort: test exited with status $want (>= 128) on v01.sh"* ]]
}

@test "ddmin shrinks 200 lines to the one line that shows the bug in 12 tests" {
  run_lab "$D/mkhistory.sh" "$H" 2 2
  awk 'BEGIN {
    for (i = 1; i <= 200; i++) {
      if (i == 77 || i == 143) printf "k%d\t\tz\n", i
      else printf "k%d\tv%d\tz\n", i, i
    }
  }' >"$BATS_TEST_TMPDIR/big.tsv"
  run_lab "$D/ddmin.sh" "$BATS_TEST_TMPDIR/min.tsv" "$BATS_TEST_TMPDIR/big.tsv" "$D/repro-tsvcol.sh" "$H/v02.sh" 3
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "lines: 200 -> 1" ]
  [ "${lines[1]}" = "tests: 12" ]
  # the survivor is a trigger line (two tabs in a row) and reproduces on its own
  grep -q "$TAB$TAB" "$BATS_TEST_TMPDIR/min.tsv"
  run_lab "$D/repro-tsvcol.sh" "$H/v02.sh" 3 "$BATS_TEST_TMPDIR/min.tsv"
  [ "$status" -eq 0 ]
  # and the predicate is not vacuous: the good version does not reproduce on the full input
  run_lab "$D/repro-tsvcol.sh" "$H/v01.sh" 3 "$BATS_TEST_TMPDIR/big.tsv"
  [ "$status" -eq 1 ]
}

@test "ddmin keeps both lines of a failure that needs two lines at once" {
  awk 'BEGIN {
    for (i = 1; i <= 100; i++) {
      if (i == 13) print "BEGIN"
      else if (i == 87) print "END"
      else print "line " i
    }
  }' >"$BATS_TEST_TMPDIR/pair.txt"
  run_lab "$D/ddmin.sh" "$BATS_TEST_TMPDIR/pair.out" "$BATS_TEST_TMPDIR/pair.txt" "$D/needs-begin-end.sh"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "lines: 100 -> 2" ]
  [ "${lines[1]}" = "tests: 75" ]
  printf 'BEGIN\nEND\n' >"$BATS_TEST_TMPDIR/expected.txt"
  cmp "$BATS_TEST_TMPDIR/expected.txt" "$BATS_TEST_TMPDIR/pair.out"
}

@test "ddmin refuses an input that does not reproduce the failure" {
  printf 'a\nb\nc\n' >"$BATS_TEST_TMPDIR/ok.txt"
  run_lab "$D/ddmin.sh" "$BATS_TEST_TMPDIR/ok.out" "$BATS_TEST_TMPDIR/ok.txt" "$D/needs-begin-end.sh"
  [ "$status" -eq 2 ]
  [[ $output == *"the input does not reproduce the failure"* ]]
  [ ! -e "$BATS_TEST_TMPDIR/ok.out" ]
}

@test "regress-check accepts a test that fails on the buggy tool and passes on the fix" {
  run_lab "$D/mkhistory.sh" "$H" 2 2
  run_lab "$D/regress-check.sh" "$D/test-tsvcol.sh" "$H/v02.sh" "$H/v01.sh"
  [ "$status" -eq 0 ]
  expected='old: FAIL (exit 1)
new: pass (exit 0)
accepted: the test fails without the fix and passes with it'
  [ "$output" = "$expected" ]
}

@test "regress-check rejects a test that also passes on the buggy tool" {
  run_lab "$D/mkhistory.sh" "$H" 2 2
  printf '#!/bin/sh\nexit 0\n' >"$BATS_TEST_TMPDIR/vacuous.sh"
  chmod +x "$BATS_TEST_TMPDIR/vacuous.sh"
  run_lab "$D/regress-check.sh" "$BATS_TEST_TMPDIR/vacuous.sh" "$H/v02.sh" "$H/v01.sh"
  [ "$status" -eq 1 ]
  [[ $output == *"rejected: the test passes without the fix, so it proves nothing"* ]]
}

@test "regress-check rejects a test that fails on the fix and one that cannot run" {
  run_lab "$D/mkhistory.sh" "$H" 2 2
  run_lab "$D/regress-check.sh" "$D/test-tsvcol.sh" "$H/v01.sh" "$H/v02.sh"
  [ "$status" -eq 2 ]
  [[ $output == *"rejected: the test fails with the fix"* ]]
  run_lab "$D/regress-check.sh" "$BATS_TEST_TMPDIR/no-such-test.sh" "$H/v02.sh" "$H/v01.sh"
  [ "$status" -eq 2 ]
  [[ $output == *"rejected: the test cannot run (exit 127)"* ]]
}

@test "msglint accepts a message that follows every rule" {
  msg 'tsvcol: split columns with awk' '' 'Split with awk and a literal tab.' '' \
    'Fixes: 3f9a1c0b7d2e ("tsvcol: parse columns with read")' \
    'Signed-off-by: A. Contributor <contributor@example.com>'
  run_lab "$D/msglint.sh" -s "$BATS_TEST_TMPDIR/msg.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "msglint: ok" ]
}

@test "msglint enforces the subject rules, including the 72 column boundary" {
  msg 'Fix the parser' '' 'Body.'
  lint_expect 'msglint: line 1: subject must look like "area: summary"'
  msg 'tsvcol: fix it.' '' 'Body.'
  lint_expect 'msglint: line 1: subject ends with a full stop'
  text=$(rep 69)
  msg "a: $text" '' 'Body.'
  lint_clean
  text=$(rep 70)
  msg "a: $text" '' 'Body.'
  lint_expect 'msglint: line 1: subject is longer than 72 columns'
}

@test "msglint enforces the blank second line and a body" {
  msg 'tsvcol: fix' 'body right away' 'more body'
  lint_expect 'msglint: line 2: second line must be blank'
  msg 'tsvcol: fix'
  lint_expect 'msglint: line 3: missing body: explain why the change is needed'
  : >"$BATS_TEST_TMPDIR/msg.txt"
  lint_expect 'msglint: line 1: empty message'
}

@test "msglint enforces the 72 column body limit and rejects trailing whitespace" {
  text=$(rep 72)
  msg 'tsvcol: fix' '' "$text"
  lint_clean
  text=$(rep 73)
  msg 'tsvcol: fix' '' "$text"
  lint_expect 'msglint: line 3: line is longer than 72 columns'
  msg 'tsvcol: fix' '' 'trailing space '
  lint_expect 'msglint: line 3: trailing whitespace'
  msg 'tsvcol: fix' '' "tab$TAB"
  lint_expect 'msglint: line 3: trailing whitespace'
}

@test "msglint checks the Fixes tag form and exempts it from the column limit" {
  msg 'tsvcol: fix' '' 'Body.' '' 'Fixes: 54a4f02 ("tsvcol: parse columns with read")'
  lint_expect 'msglint: line 5: Fixes: tag must be: Fixes: <12 or more hex digits> ("subject")'
  msg 'tsvcol: fix' '' 'Body.' '' 'Fixes: 54a4f0239f2e tsvcol: parse columns with read'
  lint_expect 'msglint: line 5: Fixes: tag must be: Fixes: <12 or more hex digits> ("subject")'
  text=$(rep 80)
  msg 'tsvcol: fix' '' 'Body.' '' "Fixes: 54a4f0239f2e (\"tsvcol: $text\")"
  lint_clean
}

@test "msglint -s requires a Signed-off-by name and address as the last line" {
  msg 'tsvcol: fix' '' 'Body.'
  run_lab "$D/msglint.sh" -s "$BATS_TEST_TMPDIR/msg.txt"
  [ "$status" -eq 1 ]
  [ "$output" = 'msglint: line 3: last line must be Signed-off-by: Name <address>' ]
  msg 'tsvcol: fix' '' 'Body.' '' 'Signed-off-by: A. Contributor'
  run_lab "$D/msglint.sh" -s "$BATS_TEST_TMPDIR/msg.txt"
  [ "$status" -eq 1 ]
  [ "$output" = 'msglint: line 5: last line must be Signed-off-by: Name <address>' ]
  # without -s the same messages are fine
  lint_clean
}

@test "diffcheck reports only added lines, counted in the new file" {
  cd "$BATS_TEST_TMPDIR"
  printf 'one\ntwo   \nthree\nfour\n' >old.txt
  printf 'one\ntwo\n++ marker\nthree   \n  \tindent\nfour\ntail' >new.txt
  diff -u old.txt new.txt >p.diff || [ $? -eq 1 ]
  run_lab "$D/diffcheck.sh" p.diff
  [ "$status" -eq 1 ]
  # line 2 lost its trailing blanks (a removal, not reported); the added line "++ marker" starts
  # with two plus signs but is not a file header, so the later line numbers stay right
  expected='new.txt:4: trailing whitespace
new.txt:5: space before tab in indent
new.txt:7: no newline at end of file'
  [ "$output" = "$expected" ]
}

@test "diffcheck accepts a clean patch and reads standard input" {
  cd "$BATS_TEST_TMPDIR"
  printf 'a\nb\n' >old.txt
  printf 'a\nc\n' >new.txt
  diff -u old.txt new.txt >p.diff || [ $? -eq 1 ]
  run_lab "$D/diffcheck.sh" p.diff
  [ "$status" -eq 0 ]
  [ "$output" = "diffcheck: ok" ]
  run_lab "$D/diffcheck.sh" <p.diff
  [ "$status" -eq 0 ]
  [ "$output" = "diffcheck: ok" ]
}

@test "msglint and diffcheck give the same answers under every awk installed here" {
  cd "$BATS_TEST_TMPDIR"
  msg 'Fix the parser.' 'body directly' 'Fixes: 54a4f02 ("x")' 'trailing   '
  want_msg='msglint: line 1: subject must look like "area: summary"
msglint: line 1: subject ends with a full stop
msglint: line 2: second line must be blank
msglint: line 3: Fixes: tag must be: Fixes: <12 or more hex digits> ("subject")
msglint: line 4: trailing whitespace
msglint: line 4: last line must be Signed-off-by: Name <address>'
  printf 'one\ntwo   \nthree\nfour\n' >old.txt
  printf 'one\ntwo\n++ marker\nthree   \n  \tindent\nfour\ntail' >new.txt
  diff -u old.txt new.txt >p.diff || [ $? -eq 1 ]
  want_diff='new.txt:4: trailing whitespace
new.txt:5: space before tab in indent
new.txt:7: no newline at end of file'
  lab_awks >awks.list
  count=0
  while IFS= read -r cmd; do
    count=$((count + 1))
    mkdir -p "shim.$count"
    # resolve the command now, with the real PATH, so the shim never calls itself
    real=$(command -v "${cmd%% *}")
    case $cmd in
      *" "*) real="$real ${cmd#* }" ;;
      *) ;;
    esac
    printf '#!/bin/sh\nexec %s "$@"\n' "$real" >"shim.$count/awk"
    chmod +x "shim.$count/awk"
    PATH="$PWD/shim.$count:$PATH" run_lab "$D/msglint.sh" -s "$BATS_TEST_TMPDIR/msg.txt"
    [ "$status" -eq 1 ]
    [ "$output" = "$want_msg" ]
    PATH="$PWD/shim.$count:$PATH" run_lab "$D/diffcheck.sh" p.diff
    [ "$status" -eq 1 ]
    [ "$output" = "$want_diff" ]
  done <awks.list
  [ "$count" -ge 1 ]
}

@test "the whole contribution loop prints the transcript the note shows" {
  run_lab "$D/contribution-loop.sh" "$BATS_TEST_TMPDIR/loop"
  [ "$status" -eq 0 ]
  expected='== 1. history: 64 versions, the bug lands in v41
== 2. bisect
endpoints
  v01.sh good (exit 0)
  v64.sh bad (exit 1)
search
  v32.sh good (exit 0)
  v48.sh bad (exit 1)
  v40.sh good (exit 0)
  v44.sh bad (exit 1)
  v42.sh bad (exit 1)
  v41.sh bad (exit 1)
first bad: v41.sh
tests: 6 bisect + 2 endpoint
== 3. minimize
lines: 200 -> 1
tests: 12
minimal input: k77<TAB><TAB>z
== 4. regression test
old: FAIL (exit 1)
new: pass (exit 0)
accepted: the test fails without the fix and passes with it
== 5. patch
diffcheck: ok
== 6. commit message
msglint: ok'
  [ "$output" = "$expected" ]
}
