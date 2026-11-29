#!/usr/bin/env bats
# What POSIX shells do that Elvish deliberately does not, measured in the shell under test (LAB_SHELL).
# The Elvish side is recorded in demo.expected (see run-demo.sh); no matrix image has elvish.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/contrast.sh"
  export TMPDIR="$BATS_TEST_TMPDIR"
}

@test "an unquoted expansion splits into fields, except in native zsh" {
  run_lab "$PROBE" split
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "$output" = "argc=1" ] ;;
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) [ "$output" = "argc=3" ] ;;
    *) false ;;
  esac
}

@test "a glob that matches nothing stays literal, except in native zsh where it is an error" {
  mkdir "$BATS_TEST_TMPDIR/empty"
  cd "$BATS_TEST_TMPDIR/empty"
  run_lab "$PROBE" glob
  case $(lab_shell_family) in
    zsh)
      [ "$status" -ne 0 ]
      [[ $output == *"no matches found"* ]]
      ;;
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      [ "$status" -eq 0 ]
      [ "$output" = "argc=1 first=nomatch*" ]
      ;;
    *) false ;;
  esac
}

@test "a pipeline status is the last command's, and pipefail changes it where supported" {
  run_lab_c 'set -o pipefail'
  if [ "$status" -eq 0 ]; then
    expected=$'plain=0\npipefail=3'
  else
    expected=$'plain=0\npipefail=unsupported'
  fi
  run_lab "$PROBE" pipestatus
  [ "$status" -eq 0 ]
  [ "$output" = "$expected" ]
}

@test "set -e is ignored in an if condition but stops a bare call at the first failure" {
  run_lab "$PROBE" errexit
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      [ "$status" -eq 1 ]
      [ "$output" = $'reached-in-if\nafter-if' ]
      ;;
    *) false ;;
  esac
}

@test "command substitution and the first pipeline stage run in a subshell environment" {
  run_lab "$PROBE" subshell
  [ "$status" -eq 0 ]
  [ "$output" = $'cmdsub-x=1\ncmdsub-cwd=kept\npipe-first-x=1' ]
}

@test "an imported variable is a shell variable and exporting is sticky; an unexported one stays private" {
  LABIMPORTED=from-env run_lab "$PROBE" env
  [ "$status" -eq 0 ]
  [ "$output" = $'imported=from-env\nchild-exported=second child-plain=[]' ]
}

@test "an unknown probe name fails with usage and status 64" {
  run_lab "$PROBE" nonsense
  [ "$status" -eq 64 ]
  [[ $output == *"usage: contrast.sh"* ]]
}

@test "run-demo.sh fails loudly when the elvish binary is missing" {
  run_lab "$BATS_TEST_DIRNAME/run-demo.sh" "$BATS_TEST_TMPDIR/no-such-elvish"
  [ "$status" -ne 0 ]
  [[ $output == *"[exit=127]"* || $output == *"[exit=126]"* ]]
}

@test "the recorded Elvish transcript differs from the POSIX probe on every contrasted point" {
  expected="$BATS_TEST_DIRNAME/demo.expected"
  grep -qx 'argc=1' "$expected"
  grep -qx 'exception=<unknown wildcard has no match>' "$expected"
  grep -qx 'caught=external-cmd/exited status=3' "$expected"
  grep -qx 'caught=pipeline count=2' "$expected"
  grep -qx 'cmdsub-x=2' "$expected"
  grep -qx 'cmdsub-cwd=changed' "$expected"
  grep -qx 'pipe-first-x=3' "$expected"
  # shellcheck disable=SC2016 # the dollar sign is literal text in the transcript
  grep -q '^bare-name=.*variable \$LABIMPORTED not found' "$expected"
  grep -qx 'child-exported=second child-plain=\[\]' "$expected"
  grep -qx 'after-if' "$expected"
  if grep -q 'reached-in-if' "$expected"; then false; fi
  if grep -q 'not-reached' "$expected"; then false; fi
  grep -qx '\[exit=2\]' "$expected"
}
