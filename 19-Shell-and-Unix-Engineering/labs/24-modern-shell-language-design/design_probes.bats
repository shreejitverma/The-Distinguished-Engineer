#!/usr/bin/env bats
# Bats lab for Modern Shell Language Design: the POSIX data and error model that modern shells redesign.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/design_probes.sh"
  export TMPDIR="$BATS_TEST_TMPDIR"
}

@test "a real list exists only as positional parameters; its string encoding re-splits" {
  run_lab "$PROBE" list
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    # native zsh does not field split an unquoted parameter, so the encoded string stays one word
    zsh) [ "$output" = "list=3 string=1" ] ;;
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) [ "$output" = "list=3 string=4" ] ;;
    *) false ;;
  esac
}

@test "an unquoted empty expansion is zero words, a quoted one is one, and \"\$@\" is a list while \"\$*\" is a string" {
  run_lab "$PROBE" empty
  [ "$status" -eq 0 ]
  [ "$output" = "unquoted=0 quoted=1 at=0 star=1" ]
}

@test "a newline-framed stream miscounts a file name with a newline; argv and NUL framing do not" {
  run_lab "$PROBE" records
  [ "$status" -eq 0 ]
  [ "$output" = "argv=2 lines=3 nul=2" ]
  # nothing may be left behind in the scratch directory
  leftover=$(ls -A "$BATS_TEST_TMPDIR")
  [ -z "$leftover" ]
}

@test "set -e is skipped for a function called as an if condition but obeyed for a plain call" {
  run_lab "$PROBE" errexit
  [ "$status" -eq 0 ]
  [ "$output" = "plain=[] cond=[reached yes after]" ]
}

@test "a pipeline has one status unless pipefail exists, and pipefail then reports the failing stage" {
  # decide by feature detection, not by shell name: pipefail entered POSIX in 2024 and older shells lack it
  run_lab_c '(set -o pipefail) 2>/dev/null'
  if [ "$status" -eq 0 ]; then
    expected="plain=0 pipefail=1"
  else
    expected="plain=0 pipefail=unsupported"
  fi
  run_lab "$PROBE" pipe
  [ "$output" = "$expected" ]
}

@test "the test operator, not the value, picks the type: 007 -eq 7 is true and 007 = 7 is false" {
  run_lab "$PROBE" types
  [ "$status" -eq 0 ]
  [ "$output" = "numeric=0 string=1" ]
}

@test "an unknown mode is a usage error with status 2" {
  run_lab "$PROBE" nosuchmode
  [ "$status" -eq 2 ]
  [[ "$output" == *"unknown mode nosuchmode"* ]]
}

@test "an exit status is one byte: every installed awk exits 257 as status 1" {
  awks=$(lab_awks)
  seen=0
  while IFS= read -r cmd; do
    # shellcheck disable=SC2086,SC2248 # the command name may be two words such as "busybox awk"
    run $cmd 'BEGIN { exit 257 }'
    [ "$status" -eq 1 ]
    seen=$((seen + 1))
  done <<<"$awks"
  [ "$seen" -ge 1 ]
}
