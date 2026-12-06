#!/usr/bin/env bats
# Tests for the sed, awk, and jq quick reference.
# sed, awk, and jq are external programs, so the shell under test never changes their behavior;
# utility behavior is branched on the implementation (sed_flavor, lab_awk_flavor, jq --version),
# and the shell family matters only for how the program text reaches the tool.

# shellcheck disable=SC2016 # expressions in single quotes are meant for the shell under test
# shellcheck disable=SC2030,SC2031 # bats `run` sets output and status in the test's own shell, and the check_* helpers run there too
# shellcheck disable=SC2312 # the command substitutions build expected values with printf or cat and cannot meaningfully fail

setup() {
  load ../lib/lab
  export TMPDIR=$BATS_TEST_TMPDIR
  SUMMARIZE=$BATS_TEST_DIRNAME/summarize.sh
  PARAMS=$BATS_TEST_DIRNAME/params.sh
  cd "$BATS_TEST_TMPDIR" || return 1
}

# sed_flavor: gnu, busybox, or bsd (FreeBSD and macOS), detected from the sed on PATH.
# BusyBox prints "This is not GNU sed version 4.0", so "GNU sed" alone mislabels it.
sed_flavor() {
  local out
  out=$(sed --version 2>&1 </dev/null) || true
  case $out in
    *"not GNU sed"* | *BusyBox*) echo busybox ;;
    *"GNU sed"*) echo gnu ;;
    *) echo bsd ;;
  esac
}

# assert_eq WHAT EXPECTED ACTUAL: fail with a readable message on stderr of the test.
assert_eq() {
  [ "$3" = "$2" ] || {
    printf 'FAIL %s: expected <%s> got <%s>\n' "$1" "$2" "$3" >&3
    return 1
  }
}

# nl_join: print the arguments one per line (the way `run` joins output lines).
nl_join() {
  printf '%s\n' "$@"
}

# each_awk FUNCTION: call FUNCTION once for every awk implementation installed here, passing the command.
each_awk() {
  local cmd count=0
  while IFS= read -r cmd; do
    "$1" "$cmd"
    count=$((count + 1))
  done < <(lab_awks)
  [ "$count" -gt 0 ] # an environment with no awk at all must fail, not pass silently
}

# ---------------------------------------------------------------------------------------------
# sed
# ---------------------------------------------------------------------------------------------

@test "sed: the p flag prints twice by default and once with -n (POSIX rationale)" {
  run_lab_c 'printf "a\n" | sed "s/a/A/p"'
  [ "$status" -eq 0 ]
  assert_eq "default output" "$(nl_join A A)" "$output"
  run_lab_c 'printf "a\n" | sed -n "s/a/A/p"'
  [ "$status" -eq 0 ]
  assert_eq "-n output" A "$output"
}

@test "sed: -E selects EREs and \\2\\1 swaps two groups" {
  run_lab_c 'printf "ab12\n" | sed -E "s/([a-z]+)([0-9]+)/\2\1/"'
  [ "$status" -eq 0 ]
  assert_eq "swapped" 12ab "$output"
}

@test "sed: -i with an attached suffix edits the file and keeps the original as a backup" {
  printf 'a\n' >f
  run_lab_c 'sed -i.bak "s/a/b/" f'
  [ "$status" -eq 0 ]
  assert_eq "edited" b "$(cat f)"
  assert_eq "backup" a "$(cat f.bak)"
}

@test "sed: the files are one stream by default; -s is accepted by GNU only" {
  printf 'a1\na2\n' >one
  printf 'b1\nb2\n' >two
  run_lab_c 'sed -n "\$p" one two'
  [ "$status" -eq 0 ]
  assert_eq "default stream" b2 "$output"
  run_lab_c 'sed -s -n "\$p" one two'
  case $(sed_flavor) in
    gnu)
      [ "$status" -eq 0 ]
      assert_eq "-s" "$(nl_join a2 b2)" "$output"
      ;;
    bsd | busybox) [ "$status" -ne 0 ] ;;
    *) false ;;
  esac
}

@test "sed: the POSIX a\\ form works everywhere; the one-line a text form is not POSIX" {
  script=$(printf 'a\\\ntext')
  run_lab_c 'printf "x\n" | sed "$1"' sh "$script"
  [ "$status" -eq 0 ]
  assert_eq "a\\ form" "$(nl_join x text)" "$output"
  run_lab_c 'printf "x\n" | sed "a text"'
  case $(sed_flavor) in
    gnu | busybox)
      [ "$status" -eq 0 ]
      assert_eq "one-line a" "$(nl_join x text)" "$output"
      ;;
    bsd) [ "$status" -ne 0 ] ;;
    *) false ;;
  esac
}

@test "sed: a missing final newline is preserved by GNU and BusyBox sed, and not added by BSD sed" {
  run_lab_c 'printf "a" | sed p | wc -c | tr -d " "'
  [ "$status" -eq 0 ]
  case $(sed_flavor) in
    gnu | busybox) assert_eq "bytes" 3 "$output" ;; # "a\na"
    bsd) assert_eq "bytes" 2 "$output" ;;           # "aa"
    *) false ;;
  esac
}

@test "sed: BRE \\+ is an extension of GNU sed; the ERE + is POSIX.1-2024" {
  run_lab_c 'printf "aaa\n" | sed -E "s/a+/X/"'
  [ "$status" -eq 0 ]
  assert_eq "ERE" X "$output"
  run_lab_c 'printf "aaa\n" | sed "s/a\+/X/"'
  [ "$status" -eq 0 ]
  case $(sed_flavor) in
    gnu) assert_eq "BRE \\+" X "$output" ;;
    bsd) assert_eq "BRE \\+" aaa "$output" ;;
    busybox) assert_eq "BRE \\+" X "$output" ;; # BusyBox passes the BRE to the C library regcomp (sed.c, xregcomp); measured X with glibc (Debian) and musl (Alpine)
    *) false ;;
  esac
}

# ---------------------------------------------------------------------------------------------
# awk
# ---------------------------------------------------------------------------------------------

check_dash_v_escapes() {
  local cmd=$1
  run_lab_c "KEY='a\\tb' $cmd -v 'k=a\\tb' 'BEGIN { print length(k), length(ENVIRON[\"KEY\"]) }'"
  [ "$status" -eq 0 ]
  assert_eq "$cmd -v versus ENVIRON" "3 4" "$output"
}

@test "awk: -v processes backslash escapes and ENVIRON does not" {
  each_awk check_dash_v_escapes
}

check_assignment_timing() {
  local cmd=$1
  run_lab_c "printf 'x\n' | $cmd '{ print v }' v=1"
  [ "$status" -eq 0 ]
  assert_eq "$cmd operand assignment seen by the main loop" 1 "$output"
  run_lab_c "$cmd 'BEGIN { print \"[\" v \"]\" }' v=1 </dev/null"
  [ "$status" -eq 0 ]
  assert_eq "$cmd operand assignment hidden from BEGIN" "[]" "$output"
}

@test "awk: a var=value operand is assigned after BEGIN, just before the next file" {
  each_awk check_assignment_timing
}

check_numeric_strings() {
  local cmd=$1
  run_lab_c "echo '10 9' | $cmd '{ print (\$1 > \$2), (\"10\" > \"9\"), (\$1 \"\" > \$2 \"\") }'"
  [ "$status" -eq 0 ]
  assert_eq "$cmd numeric string comparison" "1 0 0" "$output"
}

@test "awk: input fields compare as numbers, string constants and concatenations compare as strings" {
  each_awk check_numeric_strings
}

check_dash_f_t() {
  local cmd=$1
  run_lab_c "echo 'atb:c' | $cmd -Ft '{ print \$1 }'"
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2086,SC2248 # a command such as "busybox awk" must word split
  flavor=$(lab_awk_flavor $cmd)
  case $flavor in
    onetrue) assert_eq "$cmd -Ft" "atb:c" "$output" ;; # main.c, setfs(): "wart: t=>\t"
    gawk | mawk | busybox) assert_eq "$cmd -Ft" "a" "$output" ;;
    *) false ;;
  esac
}

@test "awk: -Ft means a tab only in the one true awk" {
  each_awk check_dash_f_t
}

check_field_rebuild() {
  local cmd=$1
  run_lab_c "echo '  a   b  ' | $cmd '{ \$1 = \$1; print \"[\" \$0 \"]\" }'"
  [ "$status" -eq 0 ]
  assert_eq "$cmd rebuild with OFS" "[a b]" "$output"
  run_lab_c "echo 'a b c' | $cmd '{ \$(NF + 2) = \"z\"; print; print NF }'"
  [ "$status" -eq 0 ]
  assert_eq "$cmd assignment past NF" "$(nl_join 'a b c  z' 5)" "$output"
}

@test "awk: assigning a field rebuilds the record with OFS, and a field past NF grows NF" {
  each_awk check_field_rebuild
}

check_paragraph_mode() {
  local cmd=$1
  run_lab_c "printf 'a:b\nc:d\n\ne:f\n' | $cmd 'BEGIN { RS = \"\"; FS = \":\" } { print NF }'"
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2086,SC2248 # a command such as "busybox awk" must word split
  flavor=$(lab_awk_flavor $cmd)
  case $flavor in
    mawk) assert_eq "$cmd paragraph mode" "$(nl_join 3 2)" "$output" ;;    # newline is not a field separator
    busybox) assert_eq "$cmd paragraph mode" "$(nl_join 4 3)" "$output" ;; # the last record keeps its final newline, giving an empty field
    gawk | onetrue) assert_eq "$cmd paragraph mode" "$(nl_join 4 2)" "$output" ;;
    *) false ;;
  esac
}

@test "awk: in paragraph mode (RS empty) newline is always a field separator, except in mawk" {
  each_awk check_paragraph_mode
}

check_getline_close() {
  local cmd=$1
  run_lab_c "$cmd 'BEGIN { c = \"echo hi\"; a = (c | getline x); b = (c | getline y); close(c); d = (c | getline z); print a, b, d }'"
  [ "$status" -eq 0 ]
  assert_eq "$cmd getline stream reuse" "1 0 1" "$output"
}

@test "awk: a command stream stays at EOF until close() and then runs the command again" {
  each_awk check_getline_close
}

check_pipe_close_order() {
  local cmd=$1
  run_lab_c "printf 'b\na\n' | $cmd '{ print | \"sort\" } END { close(\"sort\"); print \"done\" }'"
  [ "$status" -eq 0 ]
  assert_eq "$cmd output pipe order" "$(nl_join a b "done")" "$output"
}

@test "awk: close() on an output pipe waits for the command, so its output precedes later prints" {
  each_awk check_pipe_close_order
}

check_uninitialized() {
  local cmd=$1
  run_lab_c "$cmd 'BEGIN { print length(u), u + 0, (u == 0), (u == \"\") }'"
  [ "$status" -eq 0 ]
  assert_eq "$cmd uninitialized value" "0 0 1 1" "$output"
}

@test "awk: an uninitialized variable is both the empty string and zero" {
  each_awk check_uninitialized
}

check_begin_only() {
  local cmd=$1
  run_lab_c "$cmd 'BEGIN { print 1 + 2 }' /nonexistent/never-opened"
  [ "$status" -eq 0 ]
  assert_eq "$cmd BEGIN only" 3 "$output"
}

@test "awk: a program with only a BEGIN action never opens its file operands" {
  each_awk check_begin_only
}

# ---------------------------------------------------------------------------------------------
# jq
# ---------------------------------------------------------------------------------------------

@test "jq: -e maps the last output to 0 (truthy), 1 (false or null), and 4 (no output)" {
  run_lab_c 'echo 1 | jq -e . >/dev/null; echo $?'
  assert_eq "truthy" 0 "$output"
  run_lab_c 'echo null | jq -e . >/dev/null; echo $?'
  assert_eq "null" 1 "$output"
  run_lab_c 'echo false | jq -e . >/dev/null; echo $?'
  assert_eq "false" 1 "$output"
  run_lab_c 'echo 1 | jq -e empty >/dev/null; echo $?'
  assert_eq "no output" 4 "$output"
}

# require_jq_17: the -e exit codes were fixed in jq 1.7 (NEWS), so older releases fail the test loudly.
require_jq_17() {
  case $(jq --version) in
    jq-1.[0-6] | jq-1.[0-6].* | jq-1.[0-6]-*)
      printf 'jq 1.7 or newer is required for these -e semantics\n' >&3
      return 1
      ;;
    *) ;;
  esac
}

@test "jq: under -e the last input that produced output decides, and an input with no output cannot undo it" {
  require_jq_17
  run_lab_c 'printf "true\nfalse\n" | jq -e "select(.)" >/dev/null; echo $?'
  assert_eq "select over true, false" 0 "$output"
  run_lab_c 'printf "false\ntrue\n" | jq -e . >/dev/null; echo $?'
  assert_eq "false then true" 0 "$output"
  run_lab_c 'printf "true\nfalse\n" | jq -e . >/dev/null; echo $?'
  assert_eq "true then false" 1 "$output"
}

@test "jq: exit status is 3 for a compile error, 5 for a runtime error, 2 for a missing file" {
  run_lab_c 'jq -n "1 +" >/dev/null 2>&1; echo $?'
  assert_eq "compile error" 3 "$output"
  run_lab_c 'echo 1 | jq ".a" >/dev/null 2>&1; echo $?'
  assert_eq "runtime error" 5 "$output"
  run_lab_c 'jq . /nonexistent/never-there >/dev/null 2>&1; echo $?'
  assert_eq "missing file" 2 "$output"
}

@test "jq: invalid JSON input exits non-zero after the documents before it have been printed" {
  run_lab_c 'printf "1 {" | jq -c . 2>/dev/null; echo "status=$?"'
  [ "$status" -eq 0 ]
  case $output in
    "1"$'\n'"status="[1-9]*) ;;
    *) false ;;
  esac
}

@test "jq: a runtime error does not stop the next input, and the exit status reflects only the last input" {
  run_lab_c 'printf "\"s\"\n1\n" | jq ".+1" 2>/dev/null; echo "status=$?"'
  [ "$status" -eq 0 ]
  assert_eq "error first" "$(nl_join 2 status=0)" "$output"
  run_lab_c 'printf "1\n\"s\"\n" | jq ".+1" 2>/dev/null; echo "status=$?"'
  [ "$status" -eq 0 ]
  assert_eq "error last" "$(nl_join 2 status=5)" "$output"
}

@test "jq: // yields the right side only for false, null, and no output; 0, empty string, and [] are kept" {
  run_lab_c 'jq -nc "[false // 1, (null // 2), (0 // 3), (\"\" // 4), ([] // 5), (empty // 6)]"'
  [ "$status" -eq 0 ]
  assert_eq "alternative" '[1,2,0,"",[],6]' "$output"
}

@test "jq: --arg always binds a string and --argjson binds the parsed value" {
  run_lab_c 'jq -n --arg n 123 "\$n | type"'
  assert_eq "--arg" '"string"' "$output"
  run_lab_c 'jq -n --argjson n 123 "\$n | type"'
  assert_eq "--argjson" '"number"' "$output"
}

@test "jq: splicing a value into the program text injects, and --arg does not" {
  printf '[{"name":"a","v":1},{"name":"b","v":2}]\n' >people.json
  hostile='x" or true or "y'
  prog=".[] | select(.name == \"${hostile}\") | .v"
  run_lab_c 'jq -c "$1" people.json' sh "$prog"
  [ "$status" -eq 0 ]
  assert_eq "spliced program" "$(nl_join 1 2)" "$output"
  run_lab_c 'jq -c --arg name "$1" ".[] | select(.name == \$name) | .v" people.json' sh "$hostile"
  [ "$status" -eq 0 ]
  assert_eq "--arg program" "" "$output"
}

@test "jq: @sh output is safe to eval and round-trips a hostile string" {
  marker=$BATS_TEST_TMPDIR/pwned
  value="it's \$(touch $marker) \`touch $marker\` ; touch $marker"
  run_lab_c 'quoted=$(jq -nr --arg v "$1" "\$v | @sh") && eval "printf %s\\\\n $quoted"' sh "$value"
  [ "$status" -eq 0 ]
  assert_eq "round trip" "$value" "$output"
  [ ! -e "$marker" ]
}

@test "jq: -R reads each line as a string, including an unterminated last line" {
  run_lab_c 'printf "a\nb" | jq -R .'
  [ "$status" -eq 0 ]
  assert_eq "raw lines" "$(nl_join '"a"' '"b"')" "$output"
}

@test "jq: -s slurps concatenated documents into one array and empty input gives no output" {
  run_lab_c 'printf "{\"a\":1}{\"a\":2}" | jq -sc .'
  assert_eq "slurp" '[{"a":1},{"a":2}]' "$output"
  run_lab_c 'printf "" | jq .; echo "status=$?"'
  assert_eq "empty input" status=0 "$output"
}

@test "jq: .a? is silent on a type error and plain .a fails" {
  run_lab_c 'echo "\"s\"" | jq ".a?"; echo "status=$?"'
  assert_eq "optional" status=0 "$output"
  run_lab_c 'echo "\"s\"" | jq ".a" 2>/dev/null; echo "status=$?"'
  assert_eq "plain" status=5 "$output"
}

@test "jq: limit stops a generator that would never end" {
  run_lab_c 'jq -nc "[limit(3; range(1; infinite))]"'
  [ "$status" -eq 0 ]
  assert_eq "limit" '[1,2,3]' "$output"
}

@test "jq: objects keep insertion order unless -S or keys is used" {
  run_lab_c 'echo "{\"b\":1,\"a\":2}" | jq -c ".,keys,keys_unsorted"'
  assert_eq "order" "$(nl_join '{"b":1,"a":2}' '["a","b"]' '["b","a"]')" "$output"
  run_lab_c 'echo "{\"b\":1,\"a\":2}" | jq -cS .'
  assert_eq "-S" '{"a":2,"b":1}' "$output"
}

@test "jq: --stream emits [path, leaf] events and the closing events have length 1" {
  run_lab_c 'echo "[[],\"a\",[\"b\"]]" | jq -c --stream "select(length == 2)"'
  assert_eq "leaves" "$(nl_join '[[0],[]]' '[[1],"a"]' '[[2,0],"b"]')" "$output"
  run_lab_c 'echo "[[],\"a\",[\"b\"]]" | jq -c --stream "select(length == 1)"'
  assert_eq "closers" "$(nl_join '[[2,0]]' '[[2]]')" "$output"
}

@test "jq: @csv doubles quotes and @tsv escapes tabs; null becomes an empty field" {
  run_lab_c 'jq -nr "[\"a\\tb\", \"c\\\"d\", 1, null] | @csv, @tsv"'
  [ "$status" -eq 0 ]
  tab=$(printf '\t')
  assert_eq "csv and tsv" "$(nl_join "\"a${tab}b\",\"c\"\"d\",1," "a\\tb${tab}c\"d${tab}1${tab}")" "$output"
}

@test "jq: an integer literal above 2^53 survives . and is rounded by arithmetic" {
  run_lab_c 'echo 10000000000000001 | jq -c "[., (. + 0 == 10000000000000000)]"'
  [ "$status" -eq 0 ]
  version=$(jq --version)
  case $version in
    jq-1.[7-9]* | jq-1.[1-9][0-9]* | jq-[2-9]*) assert_eq "$version" '[10000000000000001,true]' "$output" ;;
    *) false ;;
  esac
}

# ---------------------------------------------------------------------------------------------
# the worked example and the safe-parameter script
# ---------------------------------------------------------------------------------------------

make_log() {
  printf '# service status latency_ms\r\n' >sample.log
  printf 'api 200 12\r\napi 503 31\r\n\r\nweb 200 40\napi 200 21\nweb 500 x\nweb 200 60\n' >>sample.log
}

@test "summarize: sed cleans, awk aggregates, jq shapes, and a malformed line is reported" {
  make_log
  run_lab "$SUMMARIZE" sample.log
  [ "$status" -eq 0 ]
  [[ $output == *'summarize: skipped 1 malformed line(s)'* ]]
  [[ $output == *'[{"service":"api","requests":3,"errors":1,"mean_ms":21.3},{"service":"web","requests":2,"errors":0,"mean_ms":50.0}]'* ]]
}

@test "summarize: a clean log produces only the JSON array" {
  printf 'api 200 10\napi 200 20\n' >clean.log
  run_lab "$SUMMARIZE" clean.log
  [ "$status" -eq 0 ]
  assert_eq "json" '[{"service":"api","requests":2,"errors":0,"mean_ms":15.0}]' "$output"
}

@test "summarize: a file name that starts with a dash is not read as an option" {
  printf 'api 200 10\n' >-dash.log
  run_lab "$SUMMARIZE" -dash.log
  [ "$status" -eq 0 ]
  assert_eq "json" '[{"service":"api","requests":1,"errors":0,"mean_ms":10.0}]' "$output"
}

@test "summarize: an absolute path is passed through unchanged" {
  printf 'api 200 10\n' >abs.log
  run_lab "$SUMMARIZE" "$BATS_TEST_TMPDIR/abs.log"
  [ "$status" -eq 0 ]
  assert_eq "json" '[{"service":"api","requests":1,"errors":0,"mean_ms":10.0}]' "$output"
}

@test "summarize: a missing file fails with a non-zero status and prints no JSON" {
  run_lab "$SUMMARIZE" no-such-file.log
  [ "$status" -ne 0 ]
  [[ $output != *'"service"'* ]]
}

@test "pipeline: a failing sed stage is invisible to the status of the pipeline" {
  printf 'x\n' >in
  run_lab_c 'sed "s/\(/y/" in 2>/dev/null | cat >/dev/null; echo "pipeline=$?"; if sed "s/\(/y/" in >/dev/null 2>&1; then echo alone=0; else echo alone=nonzero; fi'
  [ "$status" -eq 0 ]
  assert_eq "statuses" "$(nl_join pipeline=0 alone=nonzero)" "$output"
}

make_kv() {
  printf 'a.c\t1\nabc\t2\na/b&c\t3\n$x*\t4\n[z]\t5\n1\t6\n1.0\t7\na\\tb\t8\n' >kv.tsv
}

@test "params: awk, jq, and sed all select exactly the row whose first field equals a hostile key" {
  make_kv
  tab=$(printf '\t')
  for mode in awk jq sed; do
    run_lab "$PARAMS" "$mode" 'a.c' kv.tsv
    assert_eq "$mode a.c" "a.c${tab}1" "$output"
    run_lab "$PARAMS" "$mode" 'a/b&c' kv.tsv
    assert_eq "$mode a/b&c" "a/b&c${tab}3" "$output"
    run_lab "$PARAMS" "$mode" '$x*' kv.tsv
    assert_eq "$mode dollar-x-star" "\$x*${tab}4" "$output"
    run_lab "$PARAMS" "$mode" '[z]' kv.tsv
    assert_eq "$mode [z]" "[z]${tab}5" "$output"
    run_lab "$PARAMS" "$mode" 'a\tb' kv.tsv
    assert_eq "$mode backslash-t" "a\\tb${tab}8" "$output"
    run_lab "$PARAMS" "$mode" '1.0' kv.tsv
    assert_eq "$mode 1.0 is not 1" "1.0${tab}7" "$output"
  done
}

@test "params: a numeric-looking key compared with == matches both 1 and 1.0 in awk" {
  make_kv
  run_lab_c 'awk -F "$(printf "\t")" -v k=1.0 "\$1 == k" kv.tsv'
  [ "$status" -eq 0 ]
  assert_eq "naive awk" "$(nl_join "1$(printf '\t')6" "1.0$(printf '\t')7")" "$output"
}

@test "params: an awk program text built from the key runs the injected code" {
  make_kv
  marker=$BATS_TEST_TMPDIR/injected
  key="x\"; system(\"touch $marker\"); y = \""
  run_lab_c 'awk "BEGIN { k = \"$1\" }" </dev/null' sh "$key"
  [ -e "$marker" ]
  rm -f "$marker"
  run_lab "$PARAMS" awk "$key" kv.tsv
  [ "$status" -eq 0 ]
  [ ! -e "$marker" ]
  assert_eq "no rows" "" "$output"
}

@test "params: sed mode refuses a key that contains a newline and an unknown mode exits 2" {
  make_kv
  key=$(printf 'a\nb')
  run_lab "$PARAMS" sed "$key" kv.tsv
  [ "$status" -eq 2 ]
  run_lab "$PARAMS" perl x kv.tsv
  [ "$status" -eq 2 ]
}
