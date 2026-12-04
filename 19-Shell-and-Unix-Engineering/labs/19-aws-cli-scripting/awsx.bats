#!/usr/bin/env bats
# Tests for awsx.sh against the fake bin/aws. Every claim is about the shell side of the contract:
# the fake only reproduces behavior the AWS CLI user guide documents, so a test fails when the script's handling is wrong.

setup() {
  load ../lib/lab
  LAB_DIR=$BATS_TEST_DIRNAME
  AWSX=$LAB_DIR/awsx.sh
  export FAKE_AWS_DIR=$BATS_TEST_TMPDIR/fake
  mkdir -p "$FAKE_AWS_DIR"
  export TMPDIR=$BATS_TEST_TMPDIR
  export PATH="$LAB_DIR/bin:$PATH"
  export AWSX_NO_SLEEP=1
  unset AWS_PROFILE AWS_REGION AWS_DEFAULT_REGION AWS_ENDPOINT_URL AWS_PAGER AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN FAKE_AWS_SCENARIO
  unset AWS_IGNORE_CONFIGURED_ENDPOINT_URLS AWS_CLI_AUTO_PROMPT AWS_CLI_ERROR_FORMAT
}

calls() {
  cat "$FAKE_AWS_DIR/calls"
}

count_lines() { # count_lines PATTERN: how many lines of $output match the fixed string
  printf '%s\n' "$output" | grep -c -F -e "$1" || true
}

@test "rc-name maps every documented AWS CLI exit status and calls anything else other" {
  for pair in 0:ok 1:s3-transfer-failed 2:usage-error-or-s3-skipped 130:interrupted 252:invalid-parameter 253:bad-configuration 254:service-error 255:general-error 143:other 128:other 3:other; do
    run_lab "$AWSX" rc-name "${pair%%:*}"
    [ "$status" -eq 0 ]
    [ "$output" = "${pair#*:}" ]
  done
}

@test "backoff-cap doubles from 1 second up to the 20-second throttling cap" {
  for pair in 1:1 2:2 3:4 4:8 5:16 6:20 9:20; do
    run_lab "$AWSX" backoff-cap "${pair%%:*}"
    [ "$status" -eq 0 ]
    [ "$output" = "${pair#*:}" ]
  done
}

@test "retry rides out two throttling errors and stops at the first success" {
  FAKE_AWS_SCENARIO=throttle2 run_lab "$AWSX" retry 5 aws s3api list-objects-v2 --bucket b
  [ "$status" -eq 0 ]
  call_count=$(calls)
  [ "$call_count" = 3 ]
  line_count=$(count_lines 'ThrottlingException')
  [ "$line_count" -eq 2 ]
  line_count=$(count_lines 'awsx: retry in')
  [ "$line_count" -eq 2 ]
  line_count=$(count_lines '(cap 1s)')
  [ "$line_count" -eq 1 ]
  line_count=$(count_lines '(cap 2s)')
  [ "$line_count" -eq 1 ]
  line_count=$(count_lines 'awsx: attempts=3 rc=0')
  [ "$line_count" -eq 1 ]
  line_count=$(grep -c 'error_format=legacy$' "$FAKE_AWS_DIR/env.log")
  [ "$line_count" -eq 3 ]
}

@test "retry gives up at the attempt limit and returns the last exit status" {
  FAKE_AWS_SCENARIO=throttle2 run_lab "$AWSX" retry 2 aws s3api list-objects-v2 --bucket b
  [ "$status" -eq 254 ]
  call_count=$(calls)
  [ "$call_count" = 2 ]
  line_count=$(count_lines 'awsx: attempts=2 rc=254')
  [ "$line_count" -eq 1 ]
}

@test "retry rejects AccessDenied even when the message mentions a throttling code" {
  FAKE_AWS_SCENARIO=denied run_lab "$AWSX" retry 5 aws s3api list-objects-v2 --bucket b
  [ "$status" -eq 254 ]
  call_count=$(calls)
  [ "$call_count" = 1 ]
  line_count=$(count_lines '(AccessDenied)')
  [ "$line_count" -eq 1 ]
  line_count=$(count_lines 'awsx: attempts=1 rc=254')
  [ "$line_count" -eq 1 ]
}

@test "retry does not repeat a configuration error" {
  FAKE_AWS_SCENARIO=noconfig run_lab "$AWSX" retry 5 aws s3api list-objects-v2 --bucket b
  [ "$status" -eq 253 ]
  call_count=$(calls)
  [ "$call_count" = 1 ]
}

@test "list-keys follows NextToken across three pages and passes each token back" {
  FAKE_AWS_SCENARIO=list run_lab "$AWSX" list-keys b
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'k1\nk2\nk3\nk4\nk5\npages=3')" ]
  call_count=$(calls)
  [ "$call_count" = 3 ]
  log_line=$(sed -n 2p "$FAKE_AWS_DIR/argv.log")
  [ "$log_line" = 'call 2: <s3api> <list-objects-v2> <--bucket> <b> <--max-items> <2> <--starting-token> <tok2> <--output> <json>' ]
  log_line=$(sed -n 3p "$FAKE_AWS_DIR/argv.log")
  [ "$log_line" = 'call 3: <s3api> <list-objects-v2> <--bucket> <b> <--max-items> <2> <--starting-token> <tok4> <--output> <json>' ]
}

@test "first-key returns the key of a non-empty bucket" {
  FAKE_AWS_SCENARIO=list run_lab "$AWSX" first-key b
  [ "$status" -eq 0 ]
  [ "$output" = 's3://b/k1' ]
}

@test "first-key treats the text-output sentinel None as no result" {
  FAKE_AWS_SCENARIO=empty run_lab "$AWSX" first-key b
  [ "$status" -eq 1 ]
  [ "$output" = 'awsx: no objects in b' ]
}

@test "first-key-naive turns the sentinel None into an object name" {
  FAKE_AWS_SCENARIO=empty run_lab "$AWSX" first-key-naive b
  [ "$status" -eq 0 ]
  [ "$output" = 's3://b/None' ]
}

@test "IFS=tab read collapses an empty text-output field and shifts every later column" {
  run_lab "$AWSX" users-read
  [ "$status" -eq 0 ]
  expected=$(printf '%s\n' \
    'name=<Admin> last=<2016-06-03T18:37:29+00:00> path=</> id=<AIDA1111111111EXAMPLE>' \
    'name=<> last=</backup/> path=<AIDA2222222222EXAMPLE> id=<backup-user>' \
    'name=<> last=</> path=<AIDA3333333333EXAMPLE> id=<cli-user>')
  [ "$output" = "$expected" ]
}

@test "awk with a literal tab separator keeps the empty field under every installed awk" {
  expected=$(printf '%s\n' \
    'name=<Admin> last=<2016-06-03T18:37:29+00:00> path=</> id=<AIDA1111111111EXAMPLE>' \
    'name=<backup-user> last=<> path=</backup/> id=<AIDA2222222222EXAMPLE>' \
    'name=<cli-user> last=<> path=</> id=<AIDA3333333333EXAMPLE>')
  seen=0
  awks=$(lab_awks)
  while IFS= read -r cmd; do
    read -r -a words <<<"$cmd"
    run_lab "$AWSX" users-awk "${words[@]}"
    [ "$status" -eq 0 ]
    [ "$output" = "$expected" ]
    seen=$((seen + 1))
  done <<<"$awks"
  [ "$seen" -ge 1 ]
  run_lab "$AWSX" users-awk printf '%s\n' 'selected awk'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = 'selected awk' ]
  [ "${lines[1]}" = '-F' ]
  [ "${lines[2]}" = $'\t' ]
}

@test "a --query with text output prints None for absent values and users-query maps it to empty" {
  run_lab "$AWSX" users-query
  [ "$status" -eq 0 ]
  expected=$(printf '%s\n' \
    'name=<Admin> last=<2016-06-03T18:37:29+00:00>' \
    'name=<backup-user> last=<>' \
    'name=<cli-user> last=<>')
  [ "$output" = "$expected" ]
}

@test "checked text readers return the AWS status without emitting rows on failure" {
  for mode in users-awk users-query; do
    FAKE_AWS_SCENARIO=fail254 run_lab "$AWSX" "$mode"
    [ "$status" -eq 254 ]
    [ -z "$output" ]
  done
}

@test "hermetic pins the region and disables the pager, auto-prompt and configured endpoints" {
  AWS_PROFILE=leak AWS_DEFAULT_REGION=elsewhere AWS_ENDPOINT_URL=https://endpoint.invalid AWS_PAGER=less \
    AWS_CLI_AUTO_PROMPT=on AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=false run_lab "$AWSX" hermetic eu-west-1 aws sts get-caller-identity
  [ "$status" -eq 0 ]
  actual=$(cat "$FAKE_AWS_DIR/env.log")
  [ "$actual" = 'call 1: pager=set: profile=unset region=eu-west-1 default_region=unset endpoint=unset ignore_endpoints=true auto_prompt=off error_format=unset' ]
}

@test "without hermetic the same inherited environment reaches the CLI" {
  AWS_PROFILE=leak AWS_DEFAULT_REGION=elsewhere AWS_ENDPOINT_URL=https://endpoint.invalid AWS_PAGER=less \
    AWS_CLI_AUTO_PROMPT=on AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=false run_lab_c 'aws sts get-caller-identity'
  [ "$status" -eq 0 ]
  actual=$(cat "$FAKE_AWS_DIR/env.log")
  [ "$actual" = 'call 1: pager=set:less profile=leak region=unset default_region=elsewhere endpoint=https://endpoint.invalid ignore_endpoints=false auto_prompt=on error_format=unset' ]
}

@test "creds-env evaluates the exported variables and reports the AWS access key length" {
  FAKE_AWS_SCENARIO=list run_lab "$AWSX" creds-env
  [ "$status" -eq 0 ]
  [ "$output" = 'access-key-length=20' ]
}

@test "creds-env stops with the CLI's status when export-credentials fails" {
  FAKE_AWS_SCENARIO=noconfig run_lab "$AWSX" creds-env
  [ "$status" -eq 253 ]
  line_count=$(count_lines 'awsx: export-credentials failed (bad-configuration)')
  [ "$line_count" -eq 1 ]
  line_count=$(count_lines 'access-key-length')
  [ "$line_count" -eq 0 ]
}

@test "eval of an unchecked command substitution masks the failure and runs on without credentials" {
  FAKE_AWS_SCENARIO=noconfig run_lab "$AWSX" creds-env-naive
  [ "$status" -eq 0 ]
  line_count=$(count_lines 'access-key-length=0')
  [ "$line_count" -eq 1 ]
}

@test "a failing stage upstream of a pipe is invisible without pipefail and visible with it" {
  export FAKE_AWS_SCENARIO=fail254
  # Decide by feature detection, not by shell name: only the probe status counts.
  run_lab_c '(set -o pipefail) 2>/dev/null'
  probe=$status
  run_lab "$AWSX" pipe-status
  [ "$status" -eq 0 ]
  if [ "$probe" -eq 0 ]; then
    [ "$output" = 'plain=0 pipefail=254' ]
  else
    [ "$output" = 'plain=0 pipefail=unsupported' ]
  fi
}

@test "guard refuses file:// and fileb:// prefixes and nothing else" {
  run_lab "$AWSX" guard 'file:///etc/hostname'
  [ "$status" -eq 2 ]
  run_lab "$AWSX" guard 'fileb://secret.bin'
  [ "$status" -eq 2 ]
  run_lab "$AWSX" guard '/etc/hostname'
  [ "$status" -eq 0 ]
  [ "$output" = '/etc/hostname' ]
  run_lab "$AWSX" guard 'xfile://a'
  [ "$status" -eq 0 ]
  run_lab "$AWSX" guard 'FILE://a'
  [ "$status" -eq 0 ]
}

@test "json-quote escapes a double quote and a backslash and refuses control characters" {
  run_lab "$AWSX" json-quote 'a"b\c/d'
  [ "$status" -eq 0 ]
  [ "$output" = '"a\"b\\c/d"' ]
  run_lab "$AWSX" json-quote "$(printf 'a\tb')"
  [ "$status" -eq 2 ]
  run_lab "$AWSX" json-quote "$(printf 'a\nb')"
  [ "$status" -eq 2 ]
}

@test "ec2-filter delivers a value with a space, a glob character and a leading hyphen as one argument" {
  run_lab "$AWSX" ec2-filter 'my key*'
  [ "$status" -eq 0 ]
  actual=$(cat "$FAKE_AWS_DIR/argv.log")
  [ "$actual" = 'call 1: <ec2> <describe-instances> <--filters> <Name=tag:Name,Values=my key*> <--key-name=my key*>' ]
  rm -f "$FAKE_AWS_DIR/argv.log" "$FAKE_AWS_DIR/calls"
  run_lab "$AWSX" ec2-filter '-mykey'
  [ "$status" -eq 0 ]
  actual=$(cat "$FAKE_AWS_DIR/argv.log")
  [ "$actual" = 'call 1: <ec2> <describe-instances> <--filters> <Name=tag:Name,Values=-mykey> <--key-name=-mykey>' ]
}

@test "an unknown mode prints usage and exits 64" {
  run_lab "$AWSX" no-such-mode
  [ "$status" -eq 64 ]
}

@test "two adjacent tabs in IFS are one separator, except in native zsh which does not split" {
  # shellcheck disable=SC2016 # the code runs in the shell under test, which expands it
  run_lab_c 'tab=$(printf "\t"); x="a${tab}${tab}b"; IFS=$tab; set -- $x; echo "$#"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "$output" = 1 ] ;; # native zsh does not split an unquoted expansion
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) [ "$output" = 2 ] ;;
    *) false ;;
  esac
}

@test "nounset permits empty argument forwarding except in posh and the guard preserves arguments" {
  run_lab_c 'set -u; set --; count() { printf "argc=%s\n" "$#"; }; count "$@"' nounset-probe
  family=$(lab_shell_family)
  case $family in
    posh)
      [ "$status" -eq 1 ]
      [[ $output == *': @: parameter not set' ]]
      ;;
    bash | zsh | zsh-sh | yash | busybox | mksh | ksh93 | dash)
      [ "$status" -eq 0 ]
      [ "$output" = 'argc=0' ]
      ;;
    *) false ;;
  esac

  # shellcheck disable=SC2016 # the code runs in the shell under test, which expands it
  run_lab_c 'set -u; set --; count() { printf "argc=%s\n" "$#"; }; count ${1+"$@"}; set -- "" "a b"; count ${1+"$@"}'
  [ "$status" -eq 0 ]
  [ "$output" = $'argc=0\nargc=2' ]
}

@test "wait reports the shell's SIGTERM status for the fake AWS process" {
  # shellcheck disable=SC2016 # the code runs in the shell under test, which expands it
  FAKE_AWS_SCENARIO=terminate run_lab_c '{ aws sts get-caller-identity & wait "$!"; result=$?; } 2>/dev/null; printf "wait=%s\n" "$result"'
  [ "$status" -eq 0 ]
  call_count=$(calls)
  [ "$call_count" = 1 ]
  family=$(lab_shell_family)
  case $family in
    ksh93) [ "$output" = 'wait=271' ] ;;
    yash) [ "$output" = 'wait=399' ] ;;
    bash | zsh | zsh-sh | busybox | posh | mksh | dash) [ "$output" = 'wait=143' ] ;;
    *) false ;;
  esac
}
