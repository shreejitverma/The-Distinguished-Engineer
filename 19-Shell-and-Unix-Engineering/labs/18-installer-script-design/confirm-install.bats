#!/usr/bin/env bats
# Tests for confirm-install.sh: ask on the terminal, never on standard input.
# Every script runs through run_lab so the matrix can swap the shell (LAB_SHELL).

setup() {
  load ../lib/lab
  confirm="$BATS_TEST_DIRNAME/confirm-install.sh"
  answers="$BATS_TEST_TMPDIR/answers"
}

@test "--yes proceeds without reading anything" {
  INSTALL_TTY="$BATS_TEST_TMPDIR/does-not-exist" run_lab "$confirm" --yes
  [ "$status" -eq 0 ]
  [ "$output" = 'proceeding' ]
}

@test "a y on the terminal proceeds and the prompt goes to standard error before it" {
  printf 'y\n' >"$answers"
  INSTALL_TTY="$answers" run_lab "$confirm"
  [ "$status" -eq 0 ]
  [ "$output" = 'Install? [y/N] proceeding' ]
}

@test "anything but yes declines with exit 1, including an empty answer and end of input" {
  printf 'n\n' >"$answers"
  INSTALL_TTY="$answers" run_lab "$confirm"
  [ "$status" -eq 1 ]
  [[ "$output" == *declined ]]
  : >"$answers"
  INSTALL_TTY="$answers" run_lab "$confirm"
  [ "$status" -eq 1 ]
  printf '\n' >"$answers"
  INSTALL_TTY="$answers" run_lab "$confirm"
  [ "$status" -eq 1 ]
}

@test "with nowhere to ask it exits 3 instead of hanging or guessing" {
  INSTALL_TTY="$BATS_TEST_TMPDIR/does-not-exist" run_lab "$confirm"
  [ "$status" -eq 3 ]
  [ "$output" = 'no terminal to ask on; re-run with --yes' ]
}

@test "a y on standard input is ignored, because under curl | sh standard input is the script" {
  printf 'y\n' >"$BATS_TEST_TMPDIR/stdin-text"
  INSTALL_TTY="$BATS_TEST_TMPDIR/does-not-exist" run_lab "$confirm" <"$BATS_TEST_TMPDIR/stdin-text"
  [ "$status" -eq 3 ]
  [[ "$output" != *proceeding* ]]
}

@test "an unknown option is a usage error" {
  run_lab "$confirm" --force
  [ "$status" -eq 2 ]
}
