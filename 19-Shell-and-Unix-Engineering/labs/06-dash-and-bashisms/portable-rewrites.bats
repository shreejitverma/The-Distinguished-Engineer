#!/usr/bin/env bats
# portable-rewrites.sh must give the same answer in every shell, because its job is to replace
# constructs that only some shells accept.

setup() {
  load ../lib/lab
  REWRITES="$BATS_TEST_DIRNAME/portable-rewrites.sh"
}

@test "replace-all replaces every literal occurrence and treats glob characters literally" {
  run_lab "$REWRITES" replace-all banana an AN
  [ "$status" -eq 0 ]
  [ "$output" = bANANa ]
  run_lab "$REWRITES" replace-all 'a*b*c' '*' '-'
  [ "$output" = a-b-c ]
  run_lab "$REWRITES" replace-all abc '?' x
  [ "$output" = abc ]
}

@test "replace-all keeps backslashes and ampersands in the replacement" {
  run_lab "$REWRITES" replace-all abc b '\n&'
  [ "$status" -eq 0 ]
  [ "$output" = 'a\n&c' ]
}

@test "replace-all refuses an empty search string" {
  run_lab "$REWRITES" replace-all abc '' x
  [ "$status" -eq 2 ]
  [ "$output" = "replace-all: FROM must not be empty" ]
}

@test "substr returns characters from a zero-based offset and clamps at the end" {
  run_lab "$REWRITES" substr banana 1 3
  [ "$output" = ana ]
  run_lab "$REWRITES" substr banana 4 99
  [ "$output" = na ]
  run_lab "$REWRITES" substr banana 9 2
  [ "$output" = "" ]
  run_lab "$REWRITES" substr banana 0 0
  [ "$output" = "" ]
}

@test "substr rejects a leading-zero number that an arithmetic context would read as octal" {
  run_lab "$REWRITES" substr banana 08 1
  [ "$status" -eq 2 ]
  case $output in
    "substr: OFFSET and LENGTH must be decimal numbers without a leading zero") ;;
    *) false ;;
  esac
}

@test "upper and lower change ASCII case" {
  run_lab "$REWRITES" upper 'aBc-1'
  [ "$output" = 'ABC-1' ]
  run_lab "$REWRITES" lower 'aBc-1'
  [ "$output" = 'abc-1' ]
}

@test "indirect reads the variable named by its argument" {
  export REWRITE_TARGET='two words'
  run_lab "$REWRITES" indirect REWRITE_TARGET
  [ "$status" -eq 0 ]
  [ "$output" = 'two words' ]
}

@test "indirect refuses a name that is not an identifier and never evaluates it" {
  victim="$BATS_TEST_TMPDIR/pwned"
  run_lab "$REWRITES" indirect "x;touch $victim"
  [ "$status" -eq 2 ]
  [ ! -e "$victim" ]
  run_lab "$REWRITES" indirect '1abc'
  [ "$status" -eq 2 ]
}

@test "nth picks an element by index and reports a range error" {
  run_lab "$REWRITES" nth 1 x 'y z' w
  [ "$status" -eq 0 ]
  [ "$output" = 'y z' ]
  run_lab "$REWRITES" nth 0 only
  [ "$output" = only ]
  run_lab "$REWRITES" nth 3 a b
  [ "$status" -eq 1 ]
  [ "$output" = "nth: index out of range" ]
}

@test "contains matches a literal substring, not a pattern" {
  run_lab "$REWRITES" contains hello ell
  [ "$status" -eq 0 ]
  run_lab "$REWRITES" contains 'a*b' '*'
  [ "$status" -eq 0 ]
  run_lab "$REWRITES" contains abc '*'
  [ "$status" -eq 1 ]
}

@test "first-status reports the left side of a pipeline without PIPESTATUS" {
  printf '#!/bin/sh\nexit 3\n' >"$BATS_TEST_TMPDIR/exit3"
  printf '#!/bin/sh\necho right-side-ran\n' >"$BATS_TEST_TMPDIR/right"
  chmod +x "$BATS_TEST_TMPDIR/exit3" "$BATS_TEST_TMPDIR/right"
  run_lab "$REWRITES" first-status "$BATS_TEST_TMPDIR/exit3" "$BATS_TEST_TMPDIR/right"
  [ "$status" -eq 0 ]
  [ "$output" = $'right-side-ran\n3' ]
  run_lab "$REWRITES" first-status "$BATS_TEST_TMPDIR/exit3" cat
  [ "$output" = 3 ]
}

@test "an unknown subcommand and a wrong argument count print usage and exit 64" {
  run_lab "$REWRITES" bogus
  [ "$status" -eq 64 ]
  run_lab "$REWRITES" upper
  [ "$status" -eq 64 ]
  case $output in
    "usage: portable-rewrites.sh "*) ;;
    *) false ;;
  esac
}
