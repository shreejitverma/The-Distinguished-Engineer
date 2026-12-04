#!/usr/bin/env bats
# Tests for the GitHub Actions shell and flag lab: the runner's command-line model, the flags a
# `run:` step really gets (`sh -e {0}` and `bash --noprofile --norc -e -o pipefail {0}` with the
# shell under test standing in for sh or bash), and the GITHUB_ENV file protocol.
# shellcheck disable=SC2030,SC2031 # bats runs each test in its own shell, so per-test state is intended

setup() {
  load ../lib/lab
  unset BASH_ENV ENV
  STEP="$BATS_TEST_DIRNAME/step-command.sh"
  WRITE="$BATS_TEST_DIRNAME/envfile-write.sh"
  PARSE="$BATS_TEST_DIRNAME/envfile-parse.sh"
}

# mkscript NAME LINE...: write a script file under the test's scratch directory and print its path.
mkscript() {
  local name=$1 file
  shift
  file=$BATS_TEST_TMPDIR/$name
  printf '%s\n' "$@" >"$file"
  printf '%s\n' "$file"
}

# --- step-command.sh: how `shell:` becomes a command line ---------------------------------------

@test "an unspecified shell runs bash with the arguments of sh on a host, and plain sh in a container" {
  run_lab "$STEP" host yes
  [ "$status" -eq 0 ]
  [ "$output" = "exec=bash args=-e {0} ext=.sh" ]
  run_lab "$STEP" host no
  [ "$status" -eq 0 ]
  [ "$output" = "exec=sh args=-e {0} ext=.sh" ]
  run_lab "$STEP" container yes
  [ "$status" -eq 0 ]
  [ "$output" = "exec=sh args=-e {0} ext=.sh" ]
}

@test "the bash keyword adds --noprofile --norc and pipefail, and the sh keyword adds only -e" {
  run_lab "$STEP" host yes bash
  [ "$status" -eq 0 ]
  [ "$output" = "exec=bash args=--noprofile --norc -e -o pipefail {0} ext=.sh" ]
  run_lab "$STEP" container no sh
  [ "$status" -eq 0 ]
  [ "$output" = "exec=sh args=-e {0} ext=.sh" ]
}

@test "the other built-in keywords carry their own argument formats and extensions" {
  run_lab "$STEP" host yes python
  [ "$status" -eq 0 ]
  [ "$output" = "exec=python args={0} ext=.py" ]
  run_lab "$STEP" host yes pwsh
  [ "$status" -eq 0 ]
  [ "$output" = "exec=pwsh args=-command \". '{0}'\" ext=.ps1" ]
  run_lab "$STEP" host yes powershell
  [ "$status" -eq 0 ]
  [ "$output" = "exec=powershell args=-command \". '{0}'\" ext=.ps1" ]
  run_lab "$STEP" host yes cmd
  [ "$status" -eq 0 ]
  [ "$output" = 'exec=cmd args=/D /E:ON /V:OFF /S /C "CALL "{0}"" ext=.cmd' ]
}

@test "a custom shell string replaces the built-in flags entirely and splits at the first space" {
  run_lab "$STEP" host yes 'bash {0}'
  [ "$status" -eq 0 ]
  [ "$output" = "exec=bash args={0} ext=.sh" ]
  run_lab "$STEP" host yes 'bash -x {0}'
  [ "$status" -eq 0 ]
  [ "$output" = "exec=bash args=-x {0} ext=.sh" ]
  run_lab "$STEP" host yes 'bash    -x {0}'
  [ "$status" -eq 0 ]
  [ "$output" = "exec=bash args=-x {0} ext=.sh" ]
  run_lab "$STEP" host yes 'perl {0}'
  [ "$status" -eq 0 ]
  [ "$output" = "exec=perl args={0} ext=" ]
  run_lab "$STEP" host yes 'python -u {0}'
  [ "$status" -eq 0 ]
  [ "$output" = "exec=python args=-u {0} ext=.py" ]
}

@test "a custom shell string without {0}, and an unknown command word alone, are rejected" {
  run_lab "$STEP" host yes 'bash -e'
  [ "$status" -eq 1 ]
  [ "$output" = "step-command: invalid shell option: the shell must be a built-in or a format string containing '{0}'" ]
  run_lab "$STEP" host yes perl
  [ "$status" -eq 1 ]
  [[ "$output" == *"containing '{0}'"* ]]
}

@test "step-command rejects a bad HOST or HAS_BASH" {
  run_lab "$STEP" laptop yes
  [ "$status" -eq 2 ]
  run_lab "$STEP" host maybe
  [ "$status" -eq 2 ]
}

# --- the flags themselves, run by the shell under test ------------------------------------------

@test "-e stops the step at the first failing command and the step status is that command's status" {
  # A simple command fails here: upstream bash before 4.0 did not apply -e to a failing (...)
  # subshell (bash-4.0 CHANGES, "Changed behavior of shell when -e option is in effect"),
  # so `(exit 7)` would run on under the Alpine image's bash 3.2.57, though not Apple's.
  step=$(mkscript step.sh 'printf "one\n"' "sh -c 'exit 7'" 'printf "two\n"')
  run_lab -e "$step"
  [ "$status" -eq 7 ]
  [ "$output" = one ]
  # the same script as the custom shell `sh {0}`, with no -e
  run_lab "$step"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'one\ntwo')" ]
}

@test "without -e the status of a step is its last command's, so a trailing success hides a failure" {
  hidden=$(mkscript hidden.sh false true)
  last=$(mkscript last.sh true false)
  run_lab "$hidden"
  [ "$status" -eq 0 ]
  run_lab "$last"
  [ "$status" -eq 1 ]
  run_lab -e "$hidden"
  [ "$status" -eq 1 ]
}

@test "-e alone does not see a failing pipeline stage, which is why the bash keyword adds pipefail" {
  step=$(mkscript pipe.sh 'false | cat' 'echo reached')
  run_lab -e "$step"
  [ "$status" -eq 0 ]
  [ "$output" = reached ]
}

@test "pipeline failure under -e -o pipefail follows the shell's option support and errexit behavior" {
  family=$(lab_shell_family)
  expected_status=1
  expected_output=
  case $family in
    bash | zsh | zsh-sh | yash | busybox | mksh) ;;
    dash)
      # Upstream 0.5.12 predates pipefail, but Debian backported it in 0.5.12-7.
      run_lab_c 'set -o pipefail'
      case $status in
        0) ;;
        2)
          expected_status=2
          expected_output='Illegal option -o pipefail'
          ;;
        *) false ;;
      esac
      ;;
    posh) expected_output='pipefail: bad option' ;;
    ksh93)
      version=$(lab_shell_version)
      case $version in
        *93u+m*) ;;
        *93u+*2012*)
          expected_status=0
          expected_output=reached
          ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac

  step=$(mkscript pipe.sh 'false | cat' 'echo reached')
  LC_ALL=C run_lab -e -o pipefail "$step"
  [ "$status" -eq "$expected_status" ]
  case $expected_output in
    'Illegal option -o pipefail' | 'pipefail: bad option')
      [[ "$output" == *"$expected_output" ]]
      ;;
    *) [ "$output" = "$expected_output" ] ;;
  esac
}

@test "-e exits on a standalone failing function but is ignored in an if condition" {
  plain=$(mkscript plain.sh 'f() { false; printf "function continued\n"; }' 'f' 'printf "script continued\n"')
  guarded=$(mkscript guarded.sh 'f() { false; printf "function continued\n"; }' 'if f; then printf "condition succeeded\n"; fi')
  run_lab -e "$plain"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run_lab -e "$guarded"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'function continued\ncondition succeeded')" ]
}

@test "double brackets require a shell implementation or an external command on PATH" {
  family=$(lab_shell_family)
  # shellcheck disable=SC2016 # PATH is set inside the shell under test
  run_lab_c 'PATH=$1; [[ a = a ]] 2>/dev/null' probe "$BATS_TEST_TMPDIR"
  case $family in
    bash | zsh | zsh-sh | yash | busybox | mksh | ksh93)
      [ "$status" -eq 0 ]
      [ -z "$output" ]
      # shellcheck disable=SC2016 # PATH is set inside the shell under test
      run_lab_c 'PATH=$1; [[ a = b ]] 2>/dev/null' probe "$BATS_TEST_TMPDIR"
      [ "$status" -eq 1 ]
      [ -z "$output" ]
      ;;
    dash | posh)
      [ "$status" -eq 127 ]
      # Supply an executable to demonstrate the same lookup that finds BusyBox's [[ applet.
      helper=$(mkscript '[[' '#!/bin/sh' 'exit 42')
      chmod +x "$helper"
      # shellcheck disable=SC2016 # PATH is set inside the shell under test
      run_lab_c 'PATH=$1; [[ a = a ]]' probe "$BATS_TEST_TMPDIR"
      [ "$status" -eq 42 ]
      [ -z "$output" ]
      ;;
    *) false ;;
  esac
}

@test "each run step is a new shell: variables, exports, and the directory do not carry over" {
  mkdir "$BATS_TEST_TMPDIR/sub"
  # shellcheck disable=SC2016 # the expansions belong to the script under test
  first=$(mkscript first.sh \
    'GHA_LAB_X=1' \
    'export GHA_LAB_Y=2' \
    "cd '$BATS_TEST_TMPDIR/sub'" \
    'printf "%s %s\n" "$GHA_LAB_X" "$GHA_LAB_Y"' \
    'pwd -P')
  # shellcheck disable=SC2016 # the expansions belong to the script under test
  second=$(mkscript second.sh \
    'printf "%s %s\n" "${GHA_LAB_X-unset}" "${GHA_LAB_Y-unset}"' \
    'pwd -P')
  run_lab -e "$first"
  [ "$status" -eq 0 ]
  sub=$(cd "$BATS_TEST_TMPDIR/sub" && pwd -P)
  [ "$output" = "$(printf '1 2\n%s' "$sub")" ]
  run_lab -e "$second"
  [ "$status" -eq 0 ]
  here=$(pwd -P)
  [ "$output" = "$(printf 'unset unset\n%s' "$here")" ]
}

@test "the shebang line of a step is a comment, and the script gets its own path as \$0 and no arguments" {
  # shellcheck disable=SC2016 # the expansions belong to the script under test
  step=$(mkscript shebang.sh '#!/nonexistent/interpreter' 'printf "%s %s\n" "$0" "$#"')
  run_lab -e "$step"
  [ "$status" -eq 0 ]
  [ "$output" = "$step 0" ]
}

# --- BASH_ENV and ENV ---------------------------------------------------------------------------

# bash_env_expectation: set EXPECT to sourced when the shell under test reads BASH_ENV, else
# not-sourced; set FAMILY to the shell family. Only a non-interactive bash outside POSIX mode reads
# BASH_ENV (bash-5.3 shell.c, run_startup_files), and a bash started as sh is in POSIX mode.
bash_env_expectation() {
  FAMILY=$(lab_shell_family)
  EXPECT=not-sourced
  case $FAMILY in
    bash)
      run_lab_c '[ -o posix ] && echo posix || echo nonposix'
      [ "$status" -eq 0 ] || return 1
      case $output in
        nonposix) EXPECT=sourced ;;
        posix) ;;
        *) return 1 ;;
      esac
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) ;;
    *) return 1 ;;
  esac
}

@test "BASH_ENV runs before the step even under --noprofile --norc, in bash outside POSIX mode only" {
  bash_env_expectation
  step=$(mkscript step.sh 'printf "body\n"')
  hook=$(mkscript hook.sh 'printf "bash_env_ran\n"')
  export BASH_ENV=$hook
  if [ "$FAMILY" = bash ]; then
    run_lab --noprofile --norc -e -o pipefail "$step"
  else
    run_lab -e "$step"
  fi
  [ "$status" -eq 0 ]
  case $EXPECT in
    sourced)
      [ "$output" = "$(printf 'bash_env_ran\nbody')" ]
      run_lab --posix -e "$step"
      [ "$status" -eq 0 ]
      [ "$output" = body ]
      run_lab -p -e "$step"
      [ "$status" -eq 0 ]
      [ "$output" = body ]
      ;;
    not-sourced) [ "$output" = body ] ;;
    *) false ;;
  esac
}

@test "ENV is for interactive shells only, so a step never reads it" {
  step=$(mkscript step.sh 'printf "body\n"')
  hook=$(mkscript hook.sh 'printf "env_ran\n"')
  export ENV=$hook
  run_lab -e "$step"
  [ "$status" -eq 0 ]
  [ "$output" = body ]
}

# --- the GITHUB_ENV file protocol ---------------------------------------------------------------

@test "envfile-write uses NAME=VALUE for one line and NAME<<DELIM for several" {
  f=$BATS_TEST_TMPDIR/env
  run_lab "$WRITE" "$f" ONE 'a b=c<<d'
  [ "$status" -eq 0 ]
  run_lab "$WRITE" "$f" TWO "$(printf 'x\ny')"
  [ "$status" -eq 0 ]
  [ "$(<"$f")" = "$(printf 'ONE=a b=c<<d\nTWO<<GH_EOF_1\nx\ny\nGH_EOF_1')" ]
}

@test "envfile-write picks a delimiter that occurs nowhere in the value" {
  f=$BATS_TEST_TMPDIR/env
  run_lab "$WRITE" "$f" V "$(printf 'a\nGH_EOF_1\nGH_EOF_2\nb')"
  [ "$status" -eq 0 ]
  [ "$(<"$f")" = "$(printf 'V<<GH_EOF_3\na\nGH_EOF_1\nGH_EOF_2\nb\nGH_EOF_3')" ]
}

@test "envfile-write rejects a name that could change the file's structure" {
  f=$BATS_TEST_TMPDIR/env
  run_lab "$WRITE" "$f" 'A=B' x
  [ "$status" -eq 2 ]
  run_lab "$WRITE" "$f" 'A<<B' x
  [ "$status" -eq 2 ]
  run_lab "$WRITE" "$f" '1A' x
  [ "$status" -eq 2 ]
  [ ! -e "$f" ]
}

@test "envfile-parse reads both forms, skips blank lines, and shows a newline as backslash-n" {
  f=$(mkscript env 'A=1' '' 'B<<EOF' 'l1' 'l2' 'EOF' 'C=x=y<<z' 'D=' '=x')
  run_lab "$PARSE" "$f"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'A=<1>\nB=<l1\\nl2>\nC=<x=y<<z>\nD=<>\n=<x>')" ]
}

@test "the earlier of = and << picks the form, and a heredoc stops at the first line equal to the delimiter" {
  f=$(mkscript env 'A<<E=Q' 'v' 'E=Q' 'B=1<<E' 'C<<X' 'p' 'X' 'q' 'X')
  run_lab "$PARSE" "$f"
  [ "$status" -eq 1 ]
  [ "$output" = "$(printf 'A=<v>\nB=<1<<E>\nC=<p>\nerror: invalid format: q')" ]
}

@test "envfile-parse reports a missing delimiter and a malformed line, keeping the pairs before the error" {
  f=$(mkscript env 'A=1' 'B<<EOF' 'never closed')
  run_lab "$PARSE" "$f"
  [ "$status" -eq 1 ]
  [ "$output" = "$(printf 'A=<1>\nerror: matching delimiter not found: EOF')" ]
  f=$(mkscript env2 'A=1' 'no separator here')
  run_lab "$PARSE" "$f"
  [ "$status" -eq 1 ]
  [ "$output" = "$(printf 'A=<1>\nerror: invalid format: no separator here')" ]
  f=$(mkscript env3 '<<EOF' 'x' 'EOF')
  run_lab "$PARSE" "$f"
  [ "$status" -eq 1 ]
  [ "$output" = "error: name and delimiter must not be empty: <<EOF" ]
  f=$(mkscript env4 'A<<' x)
  run_lab "$PARSE" "$f"
  [ "$status" -eq 1 ]
  [ "$output" = "error: name and delimiter must not be empty: A<<" ]
}

@test "an unterminated final value line fails but an exact delimiter at EOF closes the value" {
  f=$BATS_TEST_TMPDIR/env
  printf 'A=1\nB<<EOF\nvalue' >"$f"
  run_lab "$PARSE" "$f"
  [ "$status" -eq 1 ]
  [ "$output" = "$(printf 'A=<1>\nerror: EOF marker missing new line')" ]
  printf 'A=1\nB<<EOF\nvalue\nEOF' >"$f"
  run_lab "$PARSE" "$f"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'A=<1>\nB=<value>')" ]
}

@test "echo NAME=VALUE with a newline in the value plants a second variable, and envfile-write does not" {
  title=$(printf 'hello\nINJECTED=yes')
  naive=$BATS_TEST_TMPDIR/naive
  safe=$BATS_TEST_TMPDIR/safe
  printf 'TITLE=%s\n' "$title" >"$naive"
  run_lab "$WRITE" "$safe" TITLE "$title"
  [ "$status" -eq 0 ]
  naive_bytes=$(cat "$naive" && printf '.')
  safe_bytes=$(cat "$safe" && printf '.')
  [ "$naive_bytes" = "$(printf 'TITLE=hello\nINJECTED=yes\n.')" ]
  [ "$safe_bytes" = "$(printf 'TITLE<<GH_EOF_1\nhello\nINJECTED=yes\nGH_EOF_1\n.')" ]
  run_lab "$PARSE" "$naive"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'TITLE=<hello>\nINJECTED=<yes>')" ]
  run_lab "$PARSE" "$safe"
  [ "$status" -eq 0 ]
  [ "$output" = 'TITLE=<hello\nINJECTED=yes>' ]
}

@test "a BASH_ENV planted through the env file runs in the next bash step and in no other shell's" {
  bash_env_expectation
  payload=$(mkscript payload.sh 'printf "payload_ran\n"')
  step=$(mkscript step.sh 'printf "body\n"')
  naive=$BATS_TEST_TMPDIR/naive
  printf 'TITLE=%s\n' "$(printf 'hello\nBASH_ENV=%s' "$payload")" >"$naive"
  run_lab "$PARSE" "$naive"
  [ "$status" -eq 0 ]
  planted=$(printf '%s\n' "$output" | sed -n 's/^BASH_ENV=<\(.*\)>$/\1/p')
  [ "$planted" = "$payload" ]
  export BASH_ENV=$planted
  if [ "$FAMILY" = bash ]; then
    run_lab --noprofile --norc -e -o pipefail "$step"
  else
    run_lab -e "$step"
  fi
  [ "$status" -eq 0 ]
  case $EXPECT in
    sourced) [ "$output" = "$(printf 'payload_ran\nbody')" ] ;;
    not-sourced) [ "$output" = body ] ;;
    *) false ;;
  esac
}
