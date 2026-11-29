#!/usr/bin/env bats
# Tests for The Bash Parser: POSIX.1-2024 XCU 2.3, 2.4, 2.9.3, 2.9.5, 2.10 and bash-5.3 parse.y behavior.
# Code under test runs through run_lab SCRIPT or run_lab_c CODE via labs/lib/lab.bash.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/parser-probe.sh"
  MARK="$BATS_TEST_TMPDIR/marker"
}

# gen_heredocs N FILE: write one simple command with N here-documents (bodies b1..bN) to FILE.
gen_heredocs() {
  local n=$1 file=$2 i line=cat
  for ((i = 1; i <= n; i++)); do
    line+=" <<E$i"
  done
  {
    printf '%s\n' "$line"
    for ((i = 1; i <= n; i++)); do
      printf 'b%d\nE%d\n' "$i" "$i"
    done
  } >"$file"
}

# heredoc_limit: the number of here-documents one command line may carry in the shell under test.
# bash: HEREDOC_MAX is 16 (bash-5.3 shell.h); mksh: HERES is 10 (mksh sh.h, syn.c);
# posh 0.14.1: 10, measured ("too many redirections" on the 11th); the rest keep a list.
heredoc_limit() {
  case $(lab_shell_family) in
    bash) echo 16 ;;
    mksh | posh) echo 10 ;;
    dash | zsh | zsh-sh | ksh93 | busybox | yash) echo 1000 ;;
    *) false ;;
  esac
}

# --- Grammar facts that every shell shares ---

@test "and-or lists group to the left" {
  run_lab "$PROBE" assoc
  [ "$status" -eq 0 ]
  [ "$output" = "assoc=B,D" ]
}

@test "in a list ending with an ampersand only the last and-or list is asynchronous" {
  run_lab "$PROBE" async
  [ "$status" -eq 0 ]
  [ "$output" = "x=set" ]
}

@test "a redirection after a function body is performed at call time" {
  run_lab "$PROBE" fnredir "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = "def=absent call=hi" ]
}

@test "reserved words need command position and no quoting" {
  run_lab "$PROBE" reserved
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "if then fi done" ]
  [ "${lines[1]}" = "quoted-if=127" ]
  [ "${lines[2]}" = "if,then,fi," ]
  [ "${#lines[@]}" -eq 3 ]
}

@test "probe rejects an unknown mode" {
  run_lab "$PROBE" nosuchmode
  [ "$status" -eq 64 ]
}

# --- One complete command is parsed and executed before the next is read ---

@test "a script file runs the commands before a syntax error line" {
  printf 'echo one\nfi\n' >"$BATS_TEST_TMPDIR/two-lines.sh"
  run_lab "$BATS_TEST_TMPDIR/two-lines.sh"
  [ "$status" -ne 0 ]
  [ "${lines[0]}" = "one" ]
}

@test "a syntax error later on the same line stops the earlier commands from running" {
  run_lab_c "echo ran >'$MARK'; fi"
  [ "$status" -ne 0 ]
  [ ! -e "$MARK" ]
}

@test "a -c string with a newline: most shells run the first line, zsh and posh parse it all first" {
  run_lab_c "echo ran >'$MARK'"$'\n'"fi"
  [ "$status" -ne 0 ]
  case $(lab_shell_family) in
    bash | dash | ksh93 | busybox | mksh | yash) [ -e "$MARK" ] ;;
    zsh | zsh-sh | posh) [ ! -e "$MARK" ] ;;
    *) false ;;
  esac
}

@test "-n parses a valid script without running it" {
  printf 'echo ran >%s\n' "'$MARK'" >"$BATS_TEST_TMPDIR/good.sh"
  run_lab -n "$BATS_TEST_TMPDIR/good.sh"
  [ "$status" -eq 0 ]
  [ ! -e "$MARK" ]
  # without -n the same file does run, so the absent marker above is the effect of -n
  run_lab "$BATS_TEST_TMPDIR/good.sh"
  [ "$status" -eq 0 ]
  [ -e "$MARK" ]
}

@test "-n reports a syntax error with a non-zero status" {
  printf 'echo ran >%s\nif true; then\n' "'$MARK'" >"$BATS_TEST_TMPDIR/bad.sh"
  run_lab -n "$BATS_TEST_TMPDIR/bad.sh"
  [ "$status" -ne 0 ]
  [ ! -e "$MARK" ]
}

# --- Implementation limits and bash-specific parser behavior ---

@test "the number of here-documents on one command is bounded per shell" {
  local limit n file family
  family=$(lab_shell_family)
  limit=$(heredoc_limit)
  file=$BATS_TEST_TMPDIR/heredocs.sh
  for n in 10 11 16 17; do
    gen_heredocs "$n" "$file"
    run_lab "$file"
    if [ "$n" -le "$limit" ]; then
      [ "$status" -eq 0 ]
      [ "${lines[${#lines[@]} - 1]}" = "b$n" ]
    else
      [ "$status" -ne 0 ]
      case $output in
        *"b$n"*) false ;;
        *) ;;
      esac
      if [ "$family" = bash ]; then
        [ "$status" -eq 2 ]
        case $output in
          *"maximum here-document count exceeded"*) ;;
          *) false ;;
        esac
      fi
    fi
  done
}

@test "bash names the unterminated compound command and its line; others only fail" {
  printf 'echo hi\nif true; then\n  echo a\n' >"$BATS_TEST_TMPDIR/unterminated.sh"
  run_lab "$BATS_TEST_TMPDIR/unterminated.sh"
  [ "$status" -ne 0 ]
  case $(lab_shell_family) in
    bash)
      [ "$status" -eq 2 ]
      [ "${lines[0]}" = "hi" ]
      case $(lab_shell_version) in
        5.3*)
          case $output in
            *"syntax error: unexpected end of file from \`if' command on line 2"*) ;;
            *) false ;;
          esac
          ;;
        3.* | 4.* | 5.*)
          case $output in
            *"syntax error: unexpected end of file"*) ;;
            *) false ;;
          esac
          ;;
        *) false ;;
      esac
      ;;
    zsh | zsh-sh | dash | ksh93 | busybox | mksh | yash | posh) [ -n "$output" ] ;;
    *) false ;;
  esac
}

@test "bash 5.2 and later parse the body of a command substitution when the line is read" {
  run_lab_c "echo ran >'$MARK'; echo \"\$(if)\""
  # Only an early parse fails the whole string; a deferred parse lets the outer echo succeed (bash 3.2 exits 0).
  case $(lab_shell_family) in
    bash)
      case $(lab_shell_version) in
        5.2* | 5.3*)
          [ "$status" -ne 0 ]
          [ ! -e "$MARK" ]
          ;;
        3.* | 4.* | 5.0* | 5.1*) [ -e "$MARK" ] ;;
        *) false ;;
      esac
      ;;
    dash | zsh-sh)
      [ "$status" -ne 0 ]
      [ ! -e "$MARK" ]
      ;;
    zsh) [ -e "$MARK" ] ;;
    ksh93)
      case $(lab_shell_version) in
        *93u+m*) skip "no measured claim for ksh93u+m" ;;
        *) [ -e "$MARK" ] ;;
      esac
      ;;
    busybox | mksh | yash | posh) skip "no measured claim for this shell" ;;
    *) false ;;
  esac
}
