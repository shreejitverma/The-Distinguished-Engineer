#!/usr/bin/env bats
# Tests for the kubectl-and-jq note: how a shell script should consume JSON from kubectl with jq.
# kubectl is a stub (bin/kubectl) that prints fixtures and can fail; jq is the real jq.
# Facts about the real kubectl are cited from its source in the note and are not proved here.
# shellcheck disable=SC2016 # single-quoted jq programs and fixtures hold a literal dollar sign

setup() {
  load ../lib/lab
  LAB=$BATS_TEST_DIRNAME
  PATH=$LAB/bin:$PATH
  LAB_TMP=$BATS_TEST_TMPDIR
  export PATH LAB_TMP
  cd "$BATS_TEST_TMPDIR" || return 1
}

# stub_env NAME VALUE: set a variable the kubectl stub reads, for this test only (each test runs in its own process).
stub_env() {
  export "$1=$2"
}

# lab_has_pipefail: succeed when the shell under test accepts "set -o pipefail".
lab_has_pipefail() {
  run_lab_c 'set -o pipefail'
  [ "$status" -eq 0 ]
}

@test "jq is installed and supports --raw-output0 (jq 1.7 or later)" {
  run_lab_c "jq -n --raw-output0 --arg a a '\$a' | od -An -tx1 | tr -d ' '"
  [ "$status" -eq 0 ]
  [ "$output" = 6100 ]
}

@test "jq exits 0 on success, 2 for a missing file, 3 for a compile error, 5 for a runtime error" {
  run_lab "$LAB/jq-status.sh" '{"a":1}' .a
  [ "$output" = "$(printf '1\nstatus=0')" ]
  run_lab_c 'jq . no-such-file.json >/dev/null 2>&1; echo "status=$?"'
  [ "$output" = status=2 ]
  run_lab "$LAB/jq-status.sh" '{}' '.a |'
  [ "$output" = status=3 ]
  run_lab "$LAB/jq-status.sh" '"x"' .a
  [ "$output" = status=5 ]
  run_lab "$LAB/jq-status.sh" '{' .
  [ "$output" = status=5 ]
}

@test "jq -e exits 0 for a truthy last output, 1 for null or false, 4 for no output" {
  run_lab "$LAB/jq-status.sh" '{"a":1}' -e .a
  [ "$output" = "$(printf '1\nstatus=0')" ]
  run_lab "$LAB/jq-status.sh" '{}' -e .a
  [ "$output" = "$(printf 'null\nstatus=1')" ]
  run_lab "$LAB/jq-status.sh" '{"a":false}' -e .a
  [ "$output" = "$(printf 'false\nstatus=1')" ]
  run_lab "$LAB/jq-status.sh" '{}' -e empty
  [ "$output" = status=4 ]
}

@test "jq -e judges only the last output: a truthy value followed by null exits 1" {
  run_lab "$LAB/jq-status.sh" '1 null' -e .
  [ "$output" = "$(printf '1\nnull\nstatus=1')" ]
  run_lab "$LAB/jq-status.sh" 'null 1' -e .
  [ "$output" = "$(printf 'null\n1\nstatus=0')" ]
}

@test "halt_error sets the exit status and prints its message undecorated" {
  run_lab "$LAB/jq-status.sh" '' -n --arg m bye '$m | halt_error(7)'
  [ "$output" = status=7 ]
  run_lab_c "jq -n --arg m bye '\$m | halt_error(7)' 2>&1 | od -An -c | tr -d ' '"
  [ "$output" = bye ]
}

@test "jq's exit status reflects only the last input: an earlier runtime error is lost" {
  run_lab "$LAB/jq-status.sh" '1 {"a":2}' .a
  [ "$output" = "$(printf '2\nstatus=0')" ]
  run_lab "$LAB/jq-status.sh" '{"a":2} 1' .a
  [ "$output" = "$(printf '2\nstatus=5')" ]
}

@test "jq on empty input succeeds silently, and fails with 4 under -e" {
  run_lab "$LAB/jq-status.sh" '' '.items[]'
  [ "$output" = status=0 ]
  run_lab "$LAB/jq-status.sh" '' -e '.items[]'
  [ "$output" = status=4 ]
}

@test "a failing kubectl in a plain pipeline is invisible: status 0 and no names" {
  stub_env KUBECTL_STUB fail
  run_lab "$LAB/capture.sh" naive
  [ "$status" -eq 0 ]
  case $output in
    *web-0*) false ;;
    *refused*) ;;
    *) false ;;
  esac
}

@test "pipefail turns a failing kubectl into status 1, where the shell has pipefail" {
  stub_env KUBECTL_STUB fail
  if lab_has_pipefail; then
    expected=1
  else
    expected=3
  fi
  run_lab "$LAB/capture.sh" pipefail
  [ "$status" -eq "$expected" ]
}

@test "capturing kubectl's output first fails with status 1 in every shell, with no pipefail" {
  stub_env KUBECTL_STUB fail
  run_lab "$LAB/capture.sh" capture
  [ "$status" -eq 1 ]
  case $output in
    *"capture: kubectl failed"*) ;;
    *) false ;;
  esac
}

@test "all three capture modes list the same names when kubectl succeeds" {
  expected=$(printf 'web-0\nweb-1\njob-x')
  for mode in naive pipefail capture; do
    if [ "$mode" = pipefail ] && ! lab_has_pipefail; then
      continue
    fi
    run_lab "$LAB/capture.sh" "$mode"
    [ "$status" -eq 0 ]
    [ "$output" = "$expected" ]
  done
}

@test ".items[] fails on a single object and the kind test handles both shapes" {
  stub_env KUBECTL_FIXTURE pod-web-0
  run_lab "$LAB/shape.sh" naive
  [ "$status" -eq 5 ]
  run_lab "$LAB/shape.sh" robust
  [ "$status" -eq 0 ]
  [ "$output" = web-0 ]
  stub_env KUBECTL_FIXTURE pods
  run_lab "$LAB/shape.sh" robust
  [ "$output" = "$(printf 'web-0\nweb-1\njob-x')" ]
  stub_env KUBECTL_FIXTURE empty
  run_lab "$LAB/shape.sh" robust
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "the // operator replaces false as well as null" {
  run_lab "$LAB/jq-status.sh" '{"suspend":false}' -c '.suspend // "unset"'
  [ "$output" = "$(printf '"unset"\nstatus=0')" ]
  run_lab "$LAB/jq-status.sh" '{"suspend":false}' -c 'if has("suspend") then .suspend else "unset" end'
  [ "$output" = "$(printf 'false\nstatus=0')" ]
}

@test "jq keeps a large integer literal that arithmetic then rounds to a double" {
  # have_decnum is a compile error on Debian's jq 1.7 (the function is absent) even though
  # that build still prints the full literal. Branch on the literal, which is the behavior.
  run_lab_c 'jq -n "12345678901234567890123"'
  [ "$status" -eq 0 ]
  literal=$output
  # Where have_decnum exists (jq 1.8.2 on Alpine and macOS), it must agree with the literal.
  run_lab_c 'jq -n have_decnum 2>/dev/null'
  case $status:$output in
    0:true) [ "$literal" = 12345678901234567890123 ] ;;
    0:false) [ "$literal" = 12345678901234568000000 ] ;;
    3:) ;; # compile error: the builtin is absent (Debian jq 1.7)
    *) false ;;
  esac
  run_lab "$LAB/jq-status.sh" '{"id":12345678901234567890123}' -c .id
  case $literal in
    12345678901234567890123) [ "$output" = "$(printf '12345678901234567890123\nstatus=0')" ] ;;
    12345678901234568000000) [ "$output" = "$(printf '12345678901234568000000\nstatus=0')" ] ;;
    *) false ;;
  esac
  run_lab "$LAB/jq-status.sh" '{"id":12345678901234567890123}' -c '.id + 0'
  [ "$output" = "$(printf '12345678901234568000000\nstatus=0')" ]
}

@test "--arg binds a string and --argjson binds a number" {
  run_lab "$LAB/jq-status.sh" '' -n --arg n 5 '$n + 1'
  [ "$output" = status=5 ]
  run_lab "$LAB/jq-status.sh" '' -n --argjson n 5 '$n + 1'
  [ "$output" = "$(printf '6\nstatus=0')" ]
  run_lab "$LAB/jq-status.sh" '' -nc '$ARGS.positional' --args a 'b c'
  [ "$output" = "$(printf '["a","b c"]\nstatus=0')" ]
}

@test "splicing a name into the jq program lets the name rewrite the filter; --arg does not" {
  hostile='x" or true or "'
  run_lab "$LAB/select.sh" interp "$hostile"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'web-0\nweb-1\njob-x')" ]
  run_lab "$LAB/select.sh" arg "$hostile"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run_lab "$LAB/select.sh" arg web-0
  [ "$output" = web-0 ]
}

@test "@sh quotes every value so eval keeps hostile annotations as data" {
  run_lab "$LAB/extract.sh" sh-safe
  [ "$status" -eq 0 ]
  expected=$(printf '%s\n' '5 args: <$(touch PWNED)> <it'"'"'s "quoted"> <line1' 'line2> <> <x; touch PWNED; y>')
  [ "$output" = "$expected" ]
  [ ! -e PWNED ]
}

@test "eval of jq -r output without @sh runs the data as code" {
  [ ! -e PWNED ]
  run_lab "$LAB/extract.sh" sh-unsafe
  [ -e PWNED ]
}

@test "@sh rejects an object and writes null as the bare word null" {
  run_lab "$LAB/jq-status.sh" '{"a":1}' -r @sh
  [ "$output" = status=5 ]
  run_lab "$LAB/jq-status.sh" '[null,1,true,"a b"]' -r @sh
  [ "$output" = "$(printf "null 1 true 'a b'\nstatus=0")" ]
}

@test "-r output is line oriented: one value with a newline becomes two lines" {
  run_lab "$LAB/extract.sh" lines
  [ "$status" -eq 0 ]
  case $output in
    *'line 6: <x; touch PWNED; y>'*) ;;
    *) false ;;
  esac
  case $output in
    *'line 3: <line1>'*'line 4: <line2>'*) ;;
    *) false ;;
  esac
}

@test "--raw-output0 with xargs -0 keeps a value containing a newline in one argument" {
  run_lab "$LAB/extract.sh" nul
  [ "$status" -eq 0 ]
  [ ! -e PWNED ]
  with_empty=$(printf '%s\n' '5 args: <$(touch PWNED)> <it'"'"'s "quoted"> <line1' 'line2> <> <x; touch PWNED; y>')
  without_empty=$(printf '%s\n' '4 args: <$(touch PWNED)> <it'"'"'s "quoted"> <line1' 'line2> <x; touch PWNED; y>')
  # POSIX.1-2024 makes each null byte a delimiter, so the empty element should pass (GNU and BusyBox do);
  # macOS BSD xargs drops it, so accept either a passed or a dropped element, never a merged one.
  [ "$output" = "$with_empty" ] || [ "$output" = "$without_empty" ]
}

@test "--raw-output0 refuses a string that contains a NUL" {
  run_lab "$LAB/jq-status.sh" '"a\u0000b"' --raw-output0 .
  [ "$output" = status=5 ]
}

@test "@tsv escapes tab and newline inside a value so one row stays one line" {
  run_lab_c "printf '%s' '[[\"a\\tb\",\"c\\nd\"]]' | jq -r '.[] | @tsv'"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [ "$output" = "$(printf '%s\t%s' 'a\tb' 'c\nd')" ]
}

@test "reading @tsv with a tab IFS collapses an empty field and shifts the columns" {
  run_lab "$LAB/rows.sh" tsv-bad
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'web-0|team-a|10.0.0.1\nweb-1|10.0.0.2|\njob-x|team-b|')" ]
}

@test "replacing missing fields with a sentinel in jq keeps the columns aligned" {
  run_lab "$LAB/rows.sh" tsv-good
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'web-0|team-a|10.0.0.1\nweb-1|-|10.0.0.2\njob-x|team-b|-')" ]
}

@test "a secret passed with --arg is visible in the process list; --rawfile keeps it out" {
  run_lab "$LAB/leak.sh" arg
  [ "$status" -eq 0 ]
  [ "$output" = visible ]
  run_lab "$LAB/leak.sh" rawfile
  [ "$status" -eq 0 ]
  [ "$output" = hidden ]
}

@test "kubectl diff status 1 means changes: set -e kills a naive script, a classifier does not" {
  stub_env KUBECTL_DIFF_RC 1
  run_lab "$LAB/status.sh" diff-naive
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run_lab "$LAB/status.sh" diff
  [ "$status" -eq 0 ]
  [ "$output" = 'changes found' ]
  stub_env KUBECTL_DIFF_RC 0
  run_lab "$LAB/status.sh" diff-naive
  [ "$output" = 'done' ]
  run_lab "$LAB/status.sh" diff
  [ "$output" = 'no changes' ]
}

@test "kubectl diff statuses above 1 are errors and propagate" {
  stub_env KUBECTL_DIFF_RC 2
  run_lab "$LAB/status.sh" diff
  [ "$status" -eq 2 ]
  [ "$output" = 'diff failed with status 2' ]
}

@test "auth can-i status is the answer: 0 for yes, 1 for no" {
  run_lab "$LAB/status.sh" can-i
  [ "$output" = allowed ]
  stub_env KUBECTL_CANI no
  run_lab "$LAB/status.sh" can-i
  [ "$output" = denied ]
}
