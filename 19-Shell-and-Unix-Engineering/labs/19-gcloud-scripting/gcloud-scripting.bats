#!/usr/bin/env bats
# shellcheck disable=SC2016 # the single-quoted probes pass shell or awk source as data
# shellcheck disable=SC2030,SC2031 # Bats runs each test in its own process with its own fixture environment
# Lab for the gcloud Scripting note. The real gcloud is not installed in the matrix, so a stub
# (stub/gcloud) replays the output shapes that were measured against gcloud 594.0.1; the tests
# prove the shell side: status handling, field splitting, quoting, retries, and the launcher.

setup() {
  load ../lib/lab
  LAB=$BATS_TEST_DIRNAME
  export GCLOUD_STUB_LOG=$BATS_TEST_TMPDIR/calls.log
  export GCLOUD_STUB_STATE=$BATS_TEST_TMPDIR/state
  export GCLOUD_STUB_COUNT=$BATS_TEST_TMPDIR/count
  export GC_RETRY_DELAY=0
  PATH=$LAB/stub:$PATH
  export PATH
  : >"$GCLOUD_STUB_LOG"
  unset CLOUDSDK_CORE_PROJECT CLOUDSDK_ACTIVE_CONFIG_NAME CLOUDSDK_CORE_DISABLE_PROMPTS CLOUDSDK_CONFIG GCLOUD_STUB_FAILS GCLOUD_STUB_LIST_RESULT
}

calls() {
  awk '/^CALL$/ { count++ } END { print count + 0 }' "$GCLOUD_STUB_LOG"
}

@test "an unset property prints (unset) on stderr only, so stdout is empty and the status is 0" {
  run_lab_c 'gcloud config get-value project 2>/dev/null; echo "rc=$?"'
  [ "$status" -eq 0 ]
  [ "$output" = "rc=0" ]
}

@test "capturing stderr with 2>&1 turns the (unset) marker into data" {
  run_lab_c 'v=$(gcloud config get-value project 2>&1); printf "%s" "$v"'
  [ "$status" -eq 0 ]
  [ "$output" = "(unset)" ]
}

@test "a non-default active configuration adds a notice on stderr, never on stdout" {
  export CLOUDSDK_ACTIVE_CONFIG_NAME=prod CLOUDSDK_CORE_PROJECT=demo-proj
  run_lab_c 'out=$(gcloud config get-value project 2>/dev/null); printf "%s" "$out"'
  [ "$output" = "demo-proj" ]
  run_lab_c 'err=$(gcloud config get-value project 2>&1 >/dev/null); printf "%s" "$err"'
  [ "$output" = "Your active configuration is: [prod]" ]
}

@test "gc_get_value returns 3 for an unset property and 0 with the value for a set one" {
  run_lab_c '. "$1/gc-lib.sh"; gc_get_value project; echo "rc=$?"' lab "$LAB"
  [ "$output" = "rc=3" ]
  export CLOUDSDK_CORE_PROJECT=demo-proj
  run_lab_c '. "$1/gc-lib.sh"; gc_get_value project; echo "rc=$?"' lab "$LAB"
  [ "$output" = "$(printf 'demo-proj\nrc=0')" ]
}

@test "gc_get_value passes through gcloud's failure status for an empty-string property" {
  export CLOUDSDK_CORE_PROJECT=
  run_lab_c '. "$1/gc-lib.sh"; gc_get_value project; echo "rc=$?"' lab "$LAB"
  [ "$output" = "rc=1" ]
}

@test "the --project flag beats CLOUDSDK_CORE_PROJECT in the stub as it does in gcloud" {
  export CLOUDSDK_CORE_PROJECT=from-env
  run_lab_c 'gcloud config get-value project --project=from-flag 2>/dev/null'
  [ "$output" = "from-flag" ]
  run_lab_c 'gcloud config get-value project 2>/dev/null'
  [ "$output" = "from-env" ]
}

@test "gc_prop_env derives the environment variable name from a property" {
  run_lab_c '. "$1/gc-lib.sh"; gc_prop_env core/project; gc_prop_env auth/impersonate_service_account' lab "$LAB"
  [ "$output" = "$(printf 'CLOUDSDK_CORE_PROJECT\nCLOUDSDK_AUTH_IMPERSONATE_SERVICE_ACCOUNT')" ]
}

@test "gc_init exports the config directory and the prompt switch to the gcloud child" {
  run_lab_c '. "$1/gc-lib.sh"; gc_init "$2"; gcloud config get-value project 2>/dev/null' lab "$LAB" "$BATS_TEST_TMPDIR/cfg"
  [ "$status" -eq 0 ]
  grep -qxF "env CLOUDSDK_CONFIG=$BATS_TEST_TMPDIR/cfg" "$GCLOUD_STUB_LOG"
  grep -qxF 'env CLOUDSDK_CORE_DISABLE_PROMPTS=1' "$GCLOUD_STUB_LOG"
}

@test "without gc_init the gcloud child sees neither variable" {
  run_lab_c 'gcloud config get-value project 2>/dev/null'
  grep -qxF 'env CLOUDSDK_CONFIG=UNSET' "$GCLOUD_STUB_LOG"
  grep -qxF 'env CLOUDSDK_CORE_DISABLE_PROMPTS=UNSET' "$GCLOUD_STUB_LOG"
}

@test "read with a tab IFS merges adjacent tabs, so an empty middle field shifts the row" {
  run_lab "$LAB/list-instances.sh" naive
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'web-1 34.1.1.1 us-central1-a\ndb-1 us-central1-b \ncount=2')" ]
  printf '%s\n' "$output"
}

@test "a sentinel for the empty field keeps every row at three fields" {
  run_lab "$LAB/list-instances.sh" sentinel
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'web-1 34.1.1.1 us-central1-a\ndb-1 - us-central1-b\ncount=2')" ]
  printf '%s\n' "$output"
}

@test "list-instances.sh counts zero rows for an empty successful listing" {
  export GCLOUD_STUB_LIST_RESULT=empty
  run_lab "$LAB/list-instances.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "count=0" ]
  call_count=$(calls)
  [ "$call_count" -eq 1 ]
}

@test "list-instances.sh rejects partial rows on a failed listing" {
  export GCLOUD_STUB_LIST_RESULT=partial
  run_lab "$LAB/list-instances.sh"
  [ "$status" -eq 1 ]
  [ "$output" = 'stub: instance listing failed after one row' ]
}

@test "list-instances.sh rejects an unknown mode with status 64 and never calls gcloud" {
  run_lab "$LAB/list-instances.sh" bogus
  [ "$status" -eq 64 ]
  call_count=$(calls)
  [ "$call_count" -eq 0 ]
}

@test "every installed awk keeps the empty middle field when FS is a literal tab" {
  lab_awks >"$BATS_TEST_TMPDIR/awks"
  tab=$(printf '\t')
  tested=0
  while IFS= read -r cmd; do
    # shellcheck disable=SC2086,SC2248 # "busybox awk" is a command plus a subcommand
    out=$(printf 'db-1\t\tus-central1-b\n' | $cmd -F "$tab" '{ print NF ":" $2 ":" $3 }')
    [ "$out" = "3::us-central1-b" ] || {
      echo "awk '$cmd' printed '$out'"
      false
    }
    tested=$((tested + 1))
  done <"$BATS_TEST_TMPDIR/awks"
  [ "$tested" -ge 1 ]
}

@test "an assignment from a failing command substitution reports the failure, export hides it" {
  run_lab_c 'V=$(gcloud stub fail 2>/dev/null); a=$?; export W=$(gcloud stub fail 2>/dev/null); b=$?; echo "plain=$a export=$b"'
  [ "$output" = "plain=1 export=0" ]
}

@test "set -e stops at a failing assignment but not at a command substitution inside an argument" {
  run_lab_c 'set -e; echo "$(gcloud stub fail 2>/dev/null)" >/dev/null; echo continued'
  [ "$status" -eq 0 ]
  [ "$output" = "continued" ]
  run_lab_c 'set -e; V=$(gcloud stub fail 2>/dev/null); echo continued'
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "a failing gcloud on the left of a pipe is invisible to the status" {
  run_lab_c 'gcloud stub fail 2>/dev/null | while read -r l; do :; done; echo "rc=$?"'
  [ "$output" = "rc=0" ]
}

@test "pipefail, where the shell has it, makes the same pipeline fail" {
  family=$(lab_shell_family)
  run_lab_c 'set -o pipefail'
  case $family in
    bash | zsh | zsh-sh | yash | busybox | mksh | ksh93) [ "$status" -eq 0 ] ;;
    posh) [ "$status" -ne 0 ] ;;
    dash) ;; # Check the installed build: both results have been observed for dash 0.5.12.
    *) false ;;
  esac
  if [ "$status" -eq 0 ]; then
    run_lab_c 'set -o pipefail; gcloud stub fail 2>/dev/null | while read -r l; do :; done; echo "rc=$?"'
    [ "$output" = "rc=1" ]
  else
    run_lab_c 'gcloud stub fail 2>/dev/null | while read -r l; do :; done; echo "rc=$?"'
    [ "$output" = "rc=0" ]
  fi
}

@test "capture-then-loop stops the script on a failing gcloud where a pipeline would go on" {
  run_lab_c 'rows=$(gcloud stub fail 2>/dev/null) || { echo "stopped rc=$?"; exit 0; }; echo "ran"'
  [ "$output" = "stopped rc=1" ]
}

@test "a failing command still wrote partial output on stdout" {
  run_lab_c 'gcloud stub fail 2>/dev/null; echo "rc=$?"'
  [ "$output" = "$(printf 'partial-output\nrc=1')" ]
}

@test "gc_retry succeeds on the third attempt after two transient failures" {
  export GCLOUD_STUB_FAILS=2
  run_lab_c '. "$1/gc-lib.sh"; gc_retry 3 gcloud stub flaky 2>/dev/null; echo "rc=$?"' lab "$LAB"
  [ "$output" = "$(printf 'ok-after-3\nrc=0')" ]
  call_count=$(calls)
  [ "$call_count" -eq 3 ]
}

@test "gc_retry gives up after the attempt limit and returns the last status" {
  export GCLOUD_STUB_FAILS=9
  run_lab_c '. "$1/gc-lib.sh"; gc_retry 3 gcloud stub flaky 2>/dev/null; echo "rc=$?"' lab "$LAB"
  [ "$output" = "rc=1" ]
  call_count=$(calls)
  [ "$call_count" -eq 3 ]
}

@test "gc_retry never retries status 2, the usage-error status" {
  run_lab_c '. "$1/gc-lib.sh"; gc_retry 5 gcloud no-such-group 2>/dev/null; echo "rc=$?"' lab "$LAB"
  [ "$output" = "rc=2" ]
  call_count=$(calls)
  [ "$call_count" -eq 1 ]
}

@test "an unattended delete with stdin at EOF takes the default answer and proceeds" {
  run_lab_c 'gcloud compute instances delete web-1 </dev/null 2>/dev/null; echo "rc=$?"'
  [ "$output" = "rc=0" ]
  state=$(cat "$GCLOUD_STUB_STATE")
  [ "$state" = "deleted web-1" ]
}

@test "answering n to the prompt aborts with status 1 and deletes nothing" {
  run_lab_c 'printf "n\n" | gcloud compute instances delete web-1 2>/dev/null; echo "rc=$?"'
  [ "$output" = "rc=1" ]
  [ ! -s "$GCLOUD_STUB_STATE" ] || false
}

@test "--quiet and CLOUDSDK_CORE_DISABLE_PROMPTS both suppress the prompt text" {
  run_lab_c 'gcloud compute instances delete web-1 --quiet </dev/null 2>&1 >/dev/null'
  [ "$status" -eq 0 ]
  [ "$output" = "Deleted [web-1]." ]
  export CLOUDSDK_CORE_DISABLE_PROMPTS=1
  run_lab_c 'gcloud compute instances delete web-2 </dev/null 2>&1 >/dev/null'
  [ "$output" = "Deleted [web-2]." ]
}

@test "without --quiet the prompt text reaches stderr" {
  run_lab_c 'gcloud compute instances delete web-1 </dev/null 2>&1 >/dev/null'
  case $output in
    *"Do you want to continue (Y/n)?"*) ;;
    *) false ;;
  esac
}

@test "gc_in_project adds the flag only for a non-empty project and keeps a spaced filter whole" {
  run_lab_c '. "$1/gc-lib.sh"; gc_in_project p-1 compute instances list --format=json --filter="name ~ ^web AND zone:us"' lab "$LAB"
  [ "$status" -eq 0 ]
  grep -qxF 'arg=--project=p-1' "$GCLOUD_STUB_LOG"
  grep -qxF 'arg=--filter=name ~ ^web AND zone:us' "$GCLOUD_STUB_LOG"
  : >"$GCLOUD_STUB_LOG"
  run_lab_c '. "$1/gc-lib.sh"; gc_in_project "" compute instances list --format=json' lab "$LAB"
  [ "$status" -eq 0 ]
  run grep -q -- '--project' "$GCLOUD_STUB_LOG"
  [ "$status" -eq 1 ]
}

@test "an unquoted --flatten=tags.items[] is a glob: native zsh refuses to run the command" {
  run_lab_c 'gcloud compute instances list --format=json --flatten=tags.items[]'
  case $(lab_shell_family) in
    zsh)
      [ "$status" -ne 0 ]
      call_count=$(calls)
      [ "$call_count" -eq 0 ]
      ;;
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      [ "$status" -eq 0 ]
      grep -qxF 'arg=--flatten=tags.items[]' "$GCLOUD_STUB_LOG"
      ;;
    *) false ;;
  esac
}

@test "the same flag quoted reaches gcloud intact in every shell" {
  run_lab_c 'gcloud compute instances list --format=json "--flatten=tags.items[]"'
  [ "$status" -eq 0 ]
  grep -qxF 'arg=--flatten=tags.items[]' "$GCLOUD_STUB_LOG"
}

@test "the launcher's unquoted \$CLOUDSDK_PYTHON_ARGS splits into two words except in native zsh" {
  run_lab_c 'CLOUDSDK_PYTHON_ARGS="-S -u"; set -- $CLOUDSDK_PYTHON_ARGS; echo "$#"'
  case $(lab_shell_family) in
    zsh) [ "$output" = "1" ] ;;
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) [ "$output" = "2" ] ;;
    *) false ;;
  esac
}

@test "the launcher's root-dir logic resolves an absolute path inside the install" {
  mkdir -p "$BATS_TEST_TMPDIR/sdk/bin"
  : >"$BATS_TEST_TMPDIR/sdk/bin/gcloud"
  run_lab "$LAB/root-dir.sh" "$BATS_TEST_TMPDIR/sdk/bin/gcloud"
  [ "$status" -eq 0 ]
  [ "$output" = "$BATS_TEST_TMPDIR/sdk" ]
}

@test "the launcher's root-dir logic follows a relative symlink chain to the install" {
  mkdir -p "$BATS_TEST_TMPDIR/sdk/bin" "$BATS_TEST_TMPDIR/usr/bin"
  : >"$BATS_TEST_TMPDIR/sdk/bin/gcloud"
  ln -s ../../sdk/bin/gcloud "$BATS_TEST_TMPDIR/usr/bin/gcloud-link"
  ln -s gcloud-link "$BATS_TEST_TMPDIR/usr/bin/gcloud"
  run_lab "$LAB/root-dir.sh" "$BATS_TEST_TMPDIR/usr/bin/gcloud"
  [ "$status" -eq 0 ]
  # The function does not normalise "..": compare directories, not strings.
  actual_dir=$(cd "$output" && pwd -P)
  expected_dir=$(cd "$BATS_TEST_TMPDIR/sdk" && pwd -P)
  [ "$actual_dir" = "$expected_dir" ]
  case $output in
    *..*) ;;
    *) false ;;
  esac
}

@test "plain readlink prints only the immediate target of a two-link chain" {
  : >"$BATS_TEST_TMPDIR/target"
  ln -s target "$BATS_TEST_TMPDIR/second"
  ln -s second "$BATS_TEST_TMPDIR/first"
  run_lab_c 'readlink "$1"' lab "$BATS_TEST_TMPDIR/first"
  [ "$status" -eq 0 ]
  [ "$output" = second ]
}

@test "the launcher's root-dir logic resolves a bare command name through PATH and an absolute symlink" {
  mkdir -p "$BATS_TEST_TMPDIR/sdk/bin" "$BATS_TEST_TMPDIR/usr/bin"
  printf '#!/bin/sh\n' >"$BATS_TEST_TMPDIR/sdk/bin/gcloud"
  chmod +x "$BATS_TEST_TMPDIR/sdk/bin/gcloud"
  ln -s "$BATS_TEST_TMPDIR/sdk/bin/gcloud" "$BATS_TEST_TMPDIR/usr/bin/gcloud"
  PATH=$BATS_TEST_TMPDIR/usr/bin:$PATH
  run_lab "$LAB/root-dir.sh" gcloud
  [ "$status" -eq 0 ]
  [ "$output" = "$BATS_TEST_TMPDIR/sdk" ]
}
