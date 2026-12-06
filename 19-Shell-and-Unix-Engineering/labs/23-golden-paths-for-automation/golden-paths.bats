#!/usr/bin/env bats
# shellcheck disable=SC2016,SC2312 # single-quoted code is expanded by the shell under test; assertions compare command output on purpose
# Tests for a golden path in shell: a scaffold (new-script.sh) that emits the framework, and a
# conformance check (golden-check.sh) that reports which scripts have drifted from it.
# Every script runs under the shell under test (LAB_SHELL); only the probe mode of golden-check.sh
# executes the checked script through its own #! line.

setup() {
  load ../lib/lab
  LAB="$BATS_TEST_DIRNAME"
  NEW="$LAB/new-script.sh"
  CHECK="$LAB/golden-check.sh"
  export LAB_SHELL="${LAB_SHELL:-sh}"
  export TMPDIR="$BATS_TEST_TMPDIR/tmp"
  mkdir -p "$TMPDIR"
  cd "$BATS_TEST_TMPDIR" || return 1
}

# run_split OUT ERR CMD [ARG...]: run CMD under the shell under test with stdout in OUT and stderr
# in ERR, so a test can tell the two apart; the status is the command's.
run_split() {
  run_lab_c 'o=$1; e=$2; shift 2; eval "$LAB_SHELL \"\$@\"" >"$o" 2>"$e"' split "$@"
}

# gen PATH [BODYFILE]: scaffold a script and require success.
gen() {
  if [ "$#" -ge 2 ]; then
    run_lab "$NEW" -b "$2" -p 'lab fixture' "$1"
  else
    run_lab "$NEW" -p 'lab fixture' "$1"
  fi
  [ "$status" -eq 0 ]
}

# body TEXT...: write the do_work body file "body", one argument per line.
body() {
  printf '%s\n' "$@" >body
}

# leftovers: count entries in TMPDIR, where every work directory is created.
leftovers() {
  # shellcheck disable=SC2012 # only the number of entries matters, not their names
  ls -A "$TMPDIR" | wc -l | tr -d ' '
}

# expect_one_failure FILE CHECK DETAIL [CHECKER_ARG...]: the checker fails FILE on CHECK only.
expect_one_failure() {
  local f=$1 check=$2 detail=$3
  shift 3
  run_lab "$CHECK" "$@" "$f"
  [ "$status" -eq 1 ]
  [[ $output == *"FAIL $f $check - $detail"* ]]
  [ "$(grep -c '^FAIL ' <<<"$output")" -eq 1 ]
  [ "$(grep -c '^PASS ' <<<"$output")" -eq 5 ]
  [[ $output == *"golden-check.sh: 1 file(s), 1 failure(s), 0 exempt" ]]
}

@test "new-script.sh -h prints usage on stdout only and exits 0" {
  run_split out err "$NEW" -h
  [ "$status" -eq 0 ]
  [[ $(cat out) == "Usage: new-script.sh "* ]]
  [ ! -s err ]
}

@test "new-script.sh without a PATH is a usage error: status 2, usage on stderr only" {
  run_split out err "$NEW"
  [ "$status" -eq 2 ]
  [ ! -s out ]
  [[ $(cat err) == "Usage: new-script.sh "* ]]
}

@test "new-script.sh writes an executable with the golden header and a final main call" {
  gen made
  [ -x made ]
  [ "$(sed -n 1p made)" = '#!/bin/sh' ]
  [ "$(sed -n 2p made)" = '# golden-path: v1' ]
  [ "$(sed -n 3p made)" = '# made - lab fixture' ]
  [ "$(tail -n 1 made)" = 'main ${1+"$@"}' ]
}

@test "the placeholder script stays under the 100-line rewrite threshold" {
  gen made
  [ "$(wc -l <made | tr -d ' ')" -lt 100 ]
}

@test "new-script.sh refuses to overwrite an existing file and leaves it untouched" {
  printf 'keep\n' >existing
  run_lab "$NEW" existing
  [ "$status" -eq 1 ]
  [[ $output == *"refusing to overwrite or create: existing"* ]]
  [ "$(cat existing)" = keep ]
}

@test "new-script.sh -b splices the body file into do_work" {
  body '  printf "spliced\n"'
  gen made body
  run_lab made
  [ "$status" -eq 0 ]
  [ "$output" = spliced ]
}

@test "new-script.sh -b with an unreadable body file fails and creates nothing" {
  run_lab "$NEW" -b missing-body made
  [ "$status" -eq 1 ]
  [[ $output == *"cannot read body file: missing-body"* ]]
  [ ! -e made ]
}

@test "a generated script prints usage on stdout only for -h" {
  gen made
  run_split out err made -h
  [ "$status" -eq 0 ]
  [[ $(cat out) == "Usage: made [-hn] [ARG...]"* ]]
  [ ! -s err ]
}

@test "a generated script rejects an unknown option with status 2 and usage on stderr only" {
  gen made
  run_split out err made -Z
  [ "$status" -eq 2 ]
  [ ! -s out ]
  [[ $(cat err) == *"Usage: made [-hn] [ARG...]"* ]]
}

@test "a generated script runs with no operands under set -u" {
  gen made
  run_lab made
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "-n prints each mutating command instead of running it" {
  gen made
  run_lab made a b
  [ "$status" -eq 0 ]
  [ "$output" = $'item=a\nitem=b' ]
  run_lab made -n a b
  [ "$status" -eq 0 ]
  [ "$output" = '+ printf item=%s\n a'$'\n''+ printf item=%s\n b' ]
}

@test "do_work sees an existing work directory under TMPDIR and it is gone after a normal exit" {
  body '  [ -d "$workdir" ] || die "no work directory"' '  printf "%s\n" "$workdir"'
  gen made body
  run_lab made
  [ "$status" -eq 0 ]
  [[ $output == "$TMPDIR"/made.?????? ]]
  [ ! -e "$output" ]
  [ "$(leftovers)" -eq 0 ]
}

@test "die exits with the caller's status, names the script on stderr, and still cleans up" {
  body '  die "boom" 3'
  gen made body
  run_lab made
  [ "$status" -eq 3 ]
  [ "$output" = 'made: error: boom' ]
  [ "$(leftovers)" -eq 0 ]
}

@test "a trapped signal exits 128+N, cleans up, and stops do_work" {
  local pair sig want
  local detach="$BATS_TEST_TMPDIR/detach"
  "${CC:-cc}" -O2 -o "$detach" "$LAB/../lib/detach.c"
  lab_shell_words
  for pair in HUP:129 INT:130 TERM:143; do
    sig=${pair%%:*}
    want=${pair##*:}
    body '  [ -d "$workdir" ] || die "no work directory"' "  kill -$sig \"\$\$\"" '  printf "unreachable\n"'
    rm -f "sig-$sig"
    gen "sig-$sig" body
    run_lab_c 'exec "$@"' detached "$detach" "${LAB_SHELL_WORDS[@]}" "sig-$sig"
    [ "$status" -eq "$want" ]
    [[ $output != *unreachable* ]]
    [ "$(leftovers)" -eq 0 ]
  done
}

@test "the leak check can fail: without the EXIT trap the work directory survives" {
  body '  printf "%s\n" "$workdir"'
  gen made body
  grep -vx 'trap cleanup EXIT' made >leaky
  chmod +x leaky
  run_lab leaky
  [ "$status" -eq 0 ]
  [ -d "$output" ]
  [ "$(leftovers)" -eq 1 ]
}

@test "golden-check passes the generated script and the lab's own scripts" {
  gen made
  run_lab "$CHECK" made "$NEW" "$CHECK"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^PASS ' <<<"$output")" -eq 18 ]
  [[ $output == *"golden-check.sh: 3 file(s), 0 failure(s), 0 exempt" ]]
}

@test "golden-check fails a script that lost its execute bit, and only that check" {
  gen made
  chmod -x made
  expect_one_failure made executable 'no execute permission'
}

@test "golden-check fails a CRLF shebang, and only that check" {
  gen made
  {
    printf '#!/bin/sh\r\n'
    tail -n +2 made
  } >crlf
  chmod +x crlf
  expect_one_failure crlf shebang 'carriage return at the end of line 1'
}

@test "golden-check fails an interpreter outside the allow list, and only that check" {
  gen made
  sed '1s|.*|#!/bin/zsh|' made >other
  chmod +x other
  expect_one_failure other shebang 'unexpected interpreter line'
}

@test "golden-check fails a script without set -eu, and only that check" {
  gen made
  grep -vx 'set -eu' made >lax
  chmod +x lax
  expect_one_failure lax strict "no line 'set -eu'"
}

@test "golden-check fails a script whose last line is not the main call, and only that check" {
  gen made
  grep -Fvx -e 'main ${1+"$@"}' made >nomain
  chmod +x nomain
  expect_one_failure nomain main 'last line is not a main call'
}

@test "golden-check fails a script with no template marker, and only that check" {
  gen made
  grep -v '^# golden-path:' made >unmarked
  chmod +x unmarked
  expect_one_failure unmarked template "no '# golden-path: vN' marker"
}

@test "golden-check -m flags a script generated from an older template as stale" {
  gen made
  expect_one_failure made template 'stale: v1 < v2' -m 2
  GOLDEN_MIN_VERSION=2 expect_one_failure made template 'stale: v1 < v2'
}

@test "golden-check fails a script with no getopts, and only that check" {
  gen made
  sed 's/getopts hn opt/true/' made >noopts
  chmod +x noopts
  expect_one_failure noopts options 'needs a usage() function and getopts'
}

@test "golden-check requires pipefail only for the bash interpreter line" {
  gen made
  sed '1s|.*|#!/usr/bin/env bash|' made >bashy
  chmod +x bashy
  expect_one_failure bashy strict "no line 'set -euo pipefail'"
  sed 's/^set -eu$/set -euo pipefail/' bashy >bashy2
  chmod +x bashy2
  run_lab "$CHECK" bashy2
  [ "$status" -eq 0 ]
  [ "$(grep -c '^PASS ' <<<"$output")" -eq 6 ]
}

@test "golden-check reports a missing file as a failed exists check" {
  run_lab "$CHECK" nowhere
  [ "$status" -eq 1 ]
  [[ $output == "FAIL nowhere exists - no such regular file"* ]]
  [[ $output == *"golden-check.sh: 1 file(s), 1 failure(s), 0 exempt" ]]
}

# lax_with EXEMPTION: write "lax", a generated script without set -eu plus the given header line.
lax_with() {
  rm -f made
  gen made
  {
    head -n 2 made
    printf '%s\n' "$1"
    tail -n +3 made
  } | grep -vx 'set -eu' >lax
  chmod +x lax
}

@test "an unexpired exemption turns a failed check into EXEMPT and the status stays 0" {
  lax_with '# golden-exempt: strict until=2027-01-31 reason=legacy installer'
  GOLDEN_TODAY=2026-11-29 run_lab "$CHECK" lax
  [ "$status" -eq 0 ]
  [[ $output == *"EXEMPT lax strict - until 2027-01-31"* ]]
  [[ $output == *"golden-check.sh: 1 file(s), 0 failure(s), 1 exempt" ]]
}

@test "an exemption is inclusive of its last day and fails the day after" {
  lax_with '# golden-exempt: strict until=2027-01-31 reason=legacy installer'
  GOLDEN_TODAY=2027-01-31 run_lab "$CHECK" lax
  [ "$status" -eq 0 ]
  [[ $output == *"EXEMPT lax strict - until 2027-01-31"* ]]
  GOLDEN_TODAY=2027-02-01 run_lab "$CHECK" lax
  [ "$status" -eq 1 ]
  [[ $output == *"FAIL lax strict - exemption expired 2027-01-31"* ]]
}

@test "an exemption without a reason, or for another check, does not cover the failure" {
  lax_with '# golden-exempt: strict until=2027-01-31 reason='
  GOLDEN_TODAY=2026-11-29 run_lab "$CHECK" lax
  [ "$status" -eq 1 ]
  [[ $output == *"FAIL lax strict - no line 'set -eu'"* ]]
  lax_with '# golden-exempt: main until=2027-01-31 reason=legacy installer'
  GOLDEN_TODAY=2026-11-29 run_lab "$CHECK" lax
  [ "$status" -eq 1 ]
  [[ $output == *"FAIL lax strict - no line 'set -eu'"* ]]
}

@test "golden-check -h prints usage on stdout only and exits 0" {
  run_split out err "$CHECK" -h
  [ "$status" -eq 0 ]
  [[ $(cat out) == "Usage: golden-check.sh "* ]]
  [ ! -s err ]
}

@test "golden-check rejects missing FILE, a bad -m, and a malformed GOLDEN_TODAY with status 2" {
  run_split out err "$CHECK"
  [ "$status" -eq 2 ]
  [[ $(cat err) == "Usage: golden-check.sh "* ]]
  gen made
  run_lab "$CHECK" -m two made
  [ "$status" -eq 2 ]
  [[ $output == *"-m wants a non-negative integer"* ]]
  GOLDEN_TODAY=tomorrow run_lab "$CHECK" made
  [ "$status" -eq 2 ]
  [[ $output == *"GOLDEN_TODAY must be YYYY-MM-DD"* ]]
}

@test "static checks never execute the script, the probe does" {
  canary="$BATS_TEST_TMPDIR/canary"
  {
    printf '#!/bin/sh\n# golden-path: v1\nset -eu\n'
    printf 'usage() { printf "x\\n"; }\n# getopts is only mentioned here\n'
    printf 'main() { : >%s; }\nmain ${1+"$@"}\n' "$canary"
  } >liar
  chmod +x liar
  run_lab "$CHECK" liar
  [ "$status" -eq 0 ]
  [ "$(grep -c '^PASS ' <<<"$output")" -eq 6 ]
  [ ! -e "$canary" ]
  run_lab "$CHECK" -p liar
  [ "$status" -eq 1 ]
  [[ $output == *"FAIL liar probe-help - status 0, want 0 with usage on stdout only"* ]]
  [[ $output == *"FAIL liar probe-badopt - status 0, want 2 with usage on stderr only"* ]]
  [ -e "$canary" ]
}

@test "golden-check -p passes a golden script and leaves no scratch directory" {
  gen made
  run_lab "$CHECK" -p made
  [ "$status" -eq 0 ]
  [[ $output == *"PASS made probe-help"* ]]
  [[ $output == *"PASS made probe-badopt"* ]]
  [ "$(leftovers)" -eq 0 ]
}

@test "GOLDEN_PROBE_WRAP prefixes the probe, in a scratch directory, with a minimal environment" {
  gen made
  {
    printf '#!/bin/sh\n'
    printf 'printf "%%s\\n" "$*" >>%s/wrap.log\n' "$BATS_TEST_TMPDIR"
    printf 'pwd >>%s/wrap.log\nenv >>%s/wrap.log\n' "$BATS_TEST_TMPDIR" "$BATS_TEST_TMPDIR"
    printf 'exec "$@"\n'
  } >wrap.sh
  chmod +x wrap.sh
  export GOLDEN_PROBE_WRAP="$BATS_TEST_TMPDIR/wrap.sh"
  export GOLDEN_LEAK=1
  run_lab "$CHECK" -p made
  [ "$status" -eq 0 ]
  grep -Fxq "$BATS_TEST_TMPDIR/made -h" wrap.log
  grep -Fxq "$BATS_TEST_TMPDIR/made -Z" wrap.log
  grep -Eq '/golden-check\.sh\.[A-Za-z0-9]{6}$' wrap.log
  if grep -q GOLDEN_LEAK wrap.log; then false; fi
}

@test "a variable named path breaks command lookup in native zsh and nowhere else" {
  run_lab_c 'path=/nonexistent; sed -n p </dev/null'
  case $(lab_shell_family) in
    zsh)
      [ "$status" -eq 127 ]
      [[ $output == *"command not found: sed"* ]]
      ;;
    bash | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh)
      [ "$status" -eq 0 ]
      [ -z "$output" ]
      ;;
    *) false ;;
  esac
}

@test "a script cut short does no work: before main it is a no-op, inside a function a syntax error, flat it runs half" {
  body '  printf "work-done\n"'
  gen made body
  sed '$d' made >cut-before-main
  chmod +x cut-before-main
  run_lab cut-before-main
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  sed -n '1,/^do_work() {$/p' made >cut-in-function
  chmod +x cut-in-function
  run_lab cut-in-function
  [[ $output != *work-done* ]]
  # bash 3.2 lets the EXIT trap's status replace the syntax error's when set -e is on: it exits 0.
  case $(lab_shell_family) in
    bash)
      case $(lab_shell_version) in
        3.2*) [ "$status" -eq 0 ] ;;
        *) [ "$status" -ne 0 ] ;;
      esac
      ;;
    zsh | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh) [ "$status" -ne 0 ] ;;
    *) false ;;
  esac
  printf 'printf "part1\\n"\nprintf "part2\\n"\nprintf "part3\\n"\n' | sed '$d' >flat
  chmod +x flat
  run_lab flat
  [ "$status" -eq 0 ]
  [ "$output" = $'part1\npart2' ]
}
