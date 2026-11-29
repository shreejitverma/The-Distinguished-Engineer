#!/usr/bin/env bats
# Tests for Zsh versus POSIX divergences: word splitting, glob substitution,
# nomatch, multios redirections, pipeline execution environment, special builtins,
# function argzero, arithmetic octal interpretation, and array indexing.
# shellcheck disable=SC2016 # code strings belong to the shell under test

setup() {
  load ../lib/lab
  LAB_DIR=$BATS_TEST_DIRNAME
  FAMILY=$(lab_shell_family)
  lab_shell_words
  # bash only follows the POSIX special built-in rules in posix mode (macOS /bin/sh, bash --posix)
  if [ "$FAMILY" = bash ] && "${LAB_SHELL_WORDS[@]}" -c 'case :$SHELLOPTS: in *:posix:*) exit 0 ;; esac; exit 1'; then
    FAMILY=bash-posix
  fi
}

@test "zsh_posix_divergence.sh wordsplit probes IFS field splitting" {
  run_lab "$LAB_DIR/zsh_posix_divergence.sh" wordsplit
  [ "$status" -eq 0 ]
  case $FAMILY in
    zsh)
      [ "$output" = "wordsplit: count=1 args=<alpha beta gamma>" ]
      ;;
    zsh-sh | bash | bash-posix | dash | busybox | posh | mksh | ksh93 | yash)
      [ "$output" = "wordsplit: count=3 args=<alpha beta gamma>" ]
      ;;
    *) false ;;
  esac
}

@test "zsh_posix_divergence.sh globsubst probes unquoted wildcard generation" {
  run_lab "$LAB_DIR/zsh_posix_divergence.sh" globsubst "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  case $FAMILY in
    zsh)
      [ "$output" = "globsubst: count=1" ]
      ;;
    zsh-sh | bash | bash-posix | dash | busybox | posh | mksh | ksh93 | yash)
      [ "$output" = "globsubst: count=2" ]
      ;;
    *) false ;;
  esac
}

@test "zsh_posix_divergence.sh nomatch probes unmatched glob failure" {
  run_lab "$LAB_DIR/zsh_posix_divergence.sh" nomatch "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  case $FAMILY in
    zsh)
      [ "$output" = "nomatch: error (status=1)" ]
      ;;
    zsh-sh | bash | bash-posix | dash | busybox | posh | mksh | ksh93 | yash)
      [ "$output" = "nomatch: literal" ]
      ;;
    *) false ;;
  esac
}

@test "zsh_posix_divergence.sh multios probes multiple redirection handling" {
  run_lab "$LAB_DIR/zsh_posix_divergence.sh" multios "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  case $FAMILY in
    zsh)
      [ "$output" = "multios: file1_bytes=8 file2_bytes=8" ]
      ;;
    zsh-sh | bash | bash-posix | dash | busybox | posh | mksh | ksh93 | yash)
      [ "$output" = "multios: file1_bytes=0 file2_bytes=8" ]
      ;;
    *) false ;;
  esac
}

@test "zsh_posix_divergence.sh lastpipe probes pipeline stage execution environment" {
  run_lab "$LAB_DIR/zsh_posix_divergence.sh" lastpipe
  [ "$status" -eq 0 ]
  case $FAMILY in
    zsh | ksh93)
      [ "$output" = "lastpipe: current_shell (stream_data)" ]
      ;;
    zsh-sh | bash | bash-posix | dash | busybox | posh | mksh | yash)
      [ "$output" = "lastpipe: subshell (empty)" ]
      ;;
    *) false ;;
  esac
}

@test "zsh_posix_divergence.sh special probes preceding assignment scope on special builtins" {
  run_lab "$LAB_DIR/zsh_posix_divergence.sh" special
  [ "$status" -eq 0 ]
  case $FAMILY in
    zsh | bash)
      [ "$output" = "special_builtin: transient" ]
      ;;
    zsh-sh | bash-posix | dash | busybox | posh | mksh | ksh93 | yash)
      [ "$output" = "special_builtin: persistent" ]
      ;;
    *) false ;;
  esac
}

@test "zsh_posix_divergence.sh funczero probes dollar-zero inside functions" {
  run_lab "$LAB_DIR/zsh_posix_divergence.sh" funczero
  [ "$status" -eq 0 ]
  case $FAMILY in
    zsh)
      [ "$output" = "funczero: function_name (inner_func)" ]
      ;;
    zsh-sh | bash | bash-posix | dash | busybox | posh | mksh | ksh93 | yash)
      [ "$output" = "funczero: script_name (zsh_posix_divergence.sh)" ]
      ;;
    *) false ;;
  esac
}

@test "zsh_posix_divergence.sh arithoctal probes octal leading zero interpretation" {
  run_lab "$LAB_DIR/zsh_posix_divergence.sh" arithoctal
  [ "$status" -eq 0 ]
  case $FAMILY in
    zsh | ksh93 | mksh)
      [ "$output" = "arith_octal: 010+1=11" ]
      ;;
    zsh-sh | bash | bash-posix | dash | busybox | posh | yash)
      [ "$output" = "arith_octal: 010+1=9" ]
      ;;
    *) false ;;
  esac
}

@test "special builtin dot with nonexistent file exits non-interactive shell in POSIX mode only" {
  run_lab_c '. "$BATS_TEST_TMPDIR/nonexistent_file" 2>/dev/null; echo "still_running"'
  case $FAMILY in
    zsh | bash)
      [ "$status" -eq 0 ]
      [ "$output" = "still_running" ]
      ;;
    zsh-sh | bash-posix | dash | busybox | posh | mksh | ksh93 | yash)
      [ "$status" -ne 0 ]
      [ "$output" != "still_running" ]
      ;;
    *) false ;;
  esac
}

@test "floating-point arithmetic evaluates in zsh and fails in pure integer POSIX shells" {
  run_lab_c 'echo $(( 1.5 * 2 ))'
  case $FAMILY in
    zsh | zsh-sh)
      [ "$status" -eq 0 ]
      [ "$output" = "3." ]
      ;;
    ksh93 | yash)
      [ "$status" -eq 0 ]
      [ "$output" = "3" ]
      ;;
    bash | bash-posix | dash | busybox | posh | mksh)
      [ "$status" -ne 0 ]
      ;;
    *) false ;;
  esac
}
