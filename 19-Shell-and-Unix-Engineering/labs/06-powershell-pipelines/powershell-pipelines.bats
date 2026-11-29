#!/usr/bin/env bats
# Tests for PowerShell Pipelines: the byte-stream pipeline that PowerShell's object pipeline replaces.
# Code under test runs through run_lab SCRIPT or run_lab_c CODE via labs/lib/lab.bash.
# PowerShell itself is not required: these tests prove the POSIX side of every contrast the note draws.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/pipeline-probe.sh"
}

@test "stream: a downstream stage reads record one before the producer has written record two" {
  run_lab "$PROBE" stream "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  # verdict=early means the consumer touched DIR/seen while the producer was still waiting; a pipeline
  # that buffered its input until EOF would leave the producer to time out and report verdict=blocked.
  [ "$output" = "first_read=first verdict=early" ]
}

@test "blocking: a sort stage holds every record until EOF, so the consumer is starved" {
  run_lab "$PROBE" blocking "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = "first_read=first verdict=blocked" ]
}

@test "records: a newline in a file name splits one record into two, a NUL does not" {
  run_lab "$PROBE" records "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = "newline_records=2 nul_records=1" ]
}

@test "bytes: a pipe carries NUL, high bytes, CR LF and Ctrl-Z through two external stages unchanged" {
  run_lab "$PROBE" bytes
  [ "$status" -eq 0 ]
  [ "$output" = "00ff800d0a1a" ]
}

@test "status: the pipeline status is the last stage, a leading ! negates it" {
  run_lab "$PROBE" status
  [ "$status" -eq 0 ]
  case $output in
    "last_ok=0 last_fail=1 negated=1 pipefail="*) ;;
    *) false ;;
  esac
}

@test "status: pipefail exists in every family but posh, and dash only in builds that carry it" {
  run_lab "$PROBE" status
  [ "$status" -eq 0 ]
  pf=${output##*pipefail=}
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | ksh93 | mksh | yash | busybox)
      [ "$pf" = 1 ]
      ;;
    posh)
      [ "$pf" = unsupported ]
      ;;
    dash)
      # dash 0.5.13 added pipefail upstream and Debian patched it into 0.5.12-7; older builds lack it.
      # The expectation comes from the shell itself: the probe's answer must match a direct feature test.
      run_lab_c 'set -o pipefail'
      if [ "$status" -eq 0 ]; then
        [ "$pf" = 1 ]
      else
        [ "$pf" = unsupported ]
      fi
      ;;
    *)
      false
      ;;
  esac
}

@test "lastpipe: only zsh and ksh93 keep an assignment made by the last stage" {
  run_lab "$PROBE" lastpipe
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh | ksh93)
      [ "$output" = "x=child" ]
      ;;
    bash | zsh-sh | dash | busybox | posh | mksh | yash)
      [ "$output" = "x=parent" ]
      ;;
    *)
      false
      ;;
  esac
}

@test "early: a consumer that exits early stops an endless producer" {
  run_lab "$PROBE" early
  [ "$status" -eq 0 ]
  [ "$output" = "yyy" ]
}

@test "an unknown probe mode is rejected with status 2" {
  run_lab "$PROBE" nonsense
  [ "$status" -eq 2 ]
}
