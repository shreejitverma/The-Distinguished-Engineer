#!/usr/bin/env bats
# The Oils binary itself: needs oils-for-unix (set OILS_BIN, or put oils-for-unix or osh on PATH).
# A missing binary fails every test here on purpose; nothing is skipped.
# shellcheck disable=SC2016 # the code under test is single-quoted on purpose: its expansions belong to the shell under test

setup() {
  load ../lib/lab
  SHOWARGS="$BATS_TEST_DIRNAME/../common/showargs.sh"
  DEMO="$BATS_TEST_DIRNAME/demo.ysh"
  OILS=${OILS_BIN-}
  if [ -z "$OILS" ]; then
    OILS=$(command -v oils-for-unix) || OILS=$(command -v osh) || {
      echo "oils-for-unix not found: set OILS_BIN or put oils-for-unix on PATH" >&2
      return 1
    }
  fi
  OILS=$(readlink -f "$OILS")
  [ -x "$OILS" ]
  cd "$BATS_TEST_TMPDIR" || return 1
}

# run_osh CODE [NAME [ARG...]] and run_ysh: like run_lab_c, with the shell under test replaced by an Oils applet.
run_osh() { LAB_SHELL="$OILS osh" run_lab_c "$@"; }
run_ysh() { LAB_SHELL="$OILS ysh" run_lab_c "$@"; }

@test "one binary is OSH or YSH depending on the applet name, and a bare binary name is an error" {
  ln -s "$OILS" "$BATS_TEST_TMPDIR/osh"
  ln -s "$OILS" "$BATS_TEST_TMPDIR/ysh"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  code='echo ${FOO-unset}'
  FOO=bar LAB_SHELL="$BATS_TEST_TMPDIR/osh" run_lab_c "$code"
  [ "$status" -eq 0 ]
  [ "$output" = bar ]
  FOO=bar LAB_SHELL="$BATS_TEST_TMPDIR/ysh" run_lab_c "$code"
  [ "$status" -eq 0 ]
  [ "$output" = unset ]
  LAB_SHELL="$OILS" run_lab_c 'echo hi'
  [ "$status" -ne 0 ]
  [[ $output == *applet* ]]
}

@test "OSH sets OILS_VERSION and none of the other shells' version variables" {
  run_osh 'echo "${OILS_VERSION-none}|${BASH_VERSION-nobash}|${ZSH_VERSION-nozsh}|${KSH_VERSION-noksh}"'
  [ "$status" -eq 0 ]
  [[ $output =~ ^[0-9]+\.[0-9]+\.[0-9]+\|nobash\|nozsh\|noksh$ ]]
}

@test "OSH splits and elides like bash, YSH never does, and simple_word_eval is the switch" {
  run_osh 'x="a  b"; e=; "$1" $x $e' sh "$SHOWARGS"
  [ "$output" = "2 args: <a> <b>" ]
  run_osh 'shopt -s simple_word_eval; x="a  b"; e=; "$1" $x $e' sh "$SHOWARGS"
  [ "$output" = "2 args: <a  b> <>" ]
  run_ysh 'var x = "a  b"; var e = ""; "$1" $x $e' sh "$SHOWARGS"
  [ "$output" = "2 args: <a  b> <>" ]
}

@test "OSH expands a glob held in a variable, YSH treats it as text" {
  touch a.txt b.txt
  run_osh 'p="*.txt"; "$1" $p' sh "$SHOWARGS"
  [ "$output" = "2 args: <a.txt> <b.txt>" ]
  run_ysh 'var p = "*.txt"; "$1" $p; "$1" *.txt' sh "$SHOWARGS"
  [ "$output" = "$(printf '%s\n%s' '1 args: <*.txt>' '2 args: <a.txt> <b.txt>')" ]
}

@test "OSH runs the last stage of a pipeline in the shell, so read sets the variable" {
  run_osh 'x=none; echo hi | read -r x; echo "$x"'
  [ "$output" = hi ]
}

@test "the last command of -c is exec'd in place unless a trap exists, so its pid is the shell's" {
  run_osh 'echo "$$"; /bin/sh -c '\''echo "$$"'\'''
  [ "$status" -eq 0 ]
  first=${lines[0]}
  [ "$first" = "${lines[1]}" ]
  run_osh 'trap : EXIT; echo "$$"; /bin/sh -c '\''echo "$$"'\'''
  [ "$status" -eq 0 ]
  [ "${lines[0]}" != "${lines[1]}" ]
}

@test "dynamic arithmetic cannot run a command substitution unless eval_unsafe_arith is set; YSH has no \$(( at all" {
  code='a=(5 6 7); code='\''a[$(echo ran >marker; echo 1)]'\''; echo "v=$(( code ))"'
  run_osh "$code"
  [ "$status" -ne 0 ]
  [ ! -e marker ]
  [[ $output == *"eval_unsafe_arith is off"* ]]
  LAB_SHELL="$OILS osh -O eval_unsafe_arith" run_lab_c "$code"
  [ "$status" -eq 0 ]
  [ "$output" = "v=6" ]
  [ -e marker ]
  run_ysh "$code"
  [ "$status" -ne 0 ]
  [[ $output == *no_parse_sh_arith* ]]
}

# Oils echoes the failing source line in its diagnostics, so each marker is computed ($[40 + 2] prints 42),
# which keeps it out of the echoed source and proves whether the line after a failure ran.
# The diagnostics also carry a PID, which may contain the digits 42, so a marker counts only as a whole line.

# no_line TEXT OUTPUT: succeed when no line of OUTPUT is exactly TEXT.
no_line() {
  local line
  while IFS= read -r line; do
    [ "$line" != "$1" ] || return 1
  done <<<"$2"
}
@test "errexit is off in OSH and on in YSH, and try turns a failure into _error.code with status 0" {
  run_osh 'false; echo $[40 + 2]'
  [ "$output" = 42 ]
  run_ysh 'false; echo $[40 + 2]'
  [ "$status" -eq 1 ]
  no_line 42 "$output"
  run_ysh 'try { /bin/sh -c "exit 3" }; echo "$? $[_error.code]"'
  [ "$status" -eq 0 ]
  [ "$output" = "0 3" ]
}

@test "boolstatus keeps false (1) apart from error (2): it aborts on any other status" {
  branches='{ echo $[40 + 2] } else { echo $[50 + 5] }'
  run_ysh "if boolstatus /bin/sh -c 'exit 0' $branches"
  [ "$output" = 42 ]
  run_ysh "if boolstatus /bin/sh -c 'exit 1' $branches"
  [ "$output" = 55 ]
  run_ysh "if boolstatus /bin/sh -c 'exit 2' $branches"
  [ "$status" -ne 0 ]
  no_line 42 "$output"
  no_line 55 "$output"
}

@test "command_sub_errexit makes a failed command substitution fatal in YSH but not in set -e OSH" {
  run_osh 'set -e; echo $(false) end'
  [ "$status" -eq 0 ]
  [ "$output" = end ]
  run_osh 'set -e; shopt -s command_sub_errexit; echo $(false) end'
  [ "$status" -ne 0 ]
  [[ $output != *end ]]
  run_ysh 'echo $(false) end'
  [ "$status" -ne 0 ]
  [[ $output != *end ]]
}

@test "yes | head under pipefail reports 141, sigpipe_status_ok maps it to 0, and the shell names the signal" {
  # The name is the C library's strsignal(SIGPIPE): macOS appends the number, glibc and musl do not.
  case $(uname -s) in
    Darwin) name='Broken pipe: 13' ;;
    *) name='Broken pipe' ;;
  esac
  run_osh 'set -o pipefail; yes | head -n 1 >/dev/null; echo "${PIPESTATUS[@]}"'
  [[ $output == *"$name"* ]]
  [[ $output == *"141 0" ]]
  run_osh 'shopt -s sigpipe_status_ok; yes | head -n 1 >/dev/null; echo "${PIPESTATUS[@]}"'
  [[ $output == *"0 0" ]]
  run_osh 'echo version=$OILS_VERSION'
  version=${output#version=}
  run_osh 'yes | head -n 1 >/dev/null; echo done'
  case $version in
    0.38.0) [[ $output == *"$name (core dumped)"* ]] ;; # upstream wart: see the note
    *) [[ $output == *"$name"* ]] ;;
  esac
}

@test "strict_errexit refuses a function call in a condition (OILS-ERR-301)" {
  run_osh 'shopt -s strict_errexit; set -e; f() { false; echo in-""f; }; if f; then echo ok; fi'
  [ "$status" -ne 0 ]
  [[ $output == *OILS-ERR-301* ]]
  [[ $output != *in-f* ]]
}

@test "process_sub_fail folds a failed process substitution into the status and _process_sub_status keeps each one" {
  run_osh 'diff <(false) <(true); echo "status=$?"'
  [ "$output" = "status=0" ]
  run_osh 'shopt -s process_sub_fail; diff <(false) <(true); echo "status=$?"'
  [ "$output" = "status=1" ]
  run_ysh 'try { diff <(false) <(true) }; echo "$[join(_process_sub_status, ",")]"'
  [[ $output == *"1,0" ]]
}

@test "cat and rm run as builtins even with an empty PATH, until rewrite_extern is off or a flag appears" {
  echo hello >f.txt
  LAB_SHELL="env PATH=/nonexistent $OILS osh" run_lab_c 'cat f.txt'
  [ "$status" -eq 0 ]
  [ "$output" = hello ]
  LAB_SHELL="env PATH=/nonexistent $OILS osh" run_lab_c 'cat -n f.txt'
  [ "$status" -eq 127 ]
  [[ $output == *OILS-ERR-100* ]]
  LAB_SHELL="env PATH=/nonexistent $OILS osh" run_lab_c 'shopt -u rewrite_extern; cat f.txt'
  [ "$status" -eq 127 ]
  LAB_SHELL="env PATH=/nonexistent $OILS osh" run_lab_c 'rm -f f.txt'
  [ "$status" -eq 0 ]
  [ ! -e f.txt ]
}

@test "a cat shim earlier in PATH is bypassed by the builtin rewrite unless an option or rewrite_extern is off" {
  mkdir shimbin
  printf '%s\n' '#!/bin/sh' 'echo SHIM' >shimbin/cat
  chmod +x shimbin/cat
  echo real >f.txt
  shim_shell="env PATH=$BATS_TEST_TMPDIR/shimbin:/bin:/usr/bin $OILS osh"
  LAB_SHELL=$shim_shell run_lab_c 'cat f.txt'
  [ "$output" = real ]
  LAB_SHELL=$shim_shell run_lab_c 'cat -v f.txt'
  [ "$output" = SHIM ]
  LAB_SHELL=$shim_shell run_lab_c 'shopt -u rewrite_extern; cat f.txt'
  [ "$output" = SHIM ]
}

@test "the SIGPIPE notice comes from the shell, so a redirected group silences it" {
  run_osh '{ yes | head -n 1; } 2>/dev/null; echo done'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n%s' y 'done')" ]
}

@test "OSH parses statically: osh -n prints the tree without running, and \$((cd / && ls)) is a parse error" {
  LAB_SHELL="$OILS osh -n" run_lab_c 'touch marker'
  [ "$status" -eq 0 ]
  [[ $output == "(C "* ]]
  [ ! -e marker ]
  LAB_SHELL="$OILS osh -n" run_lab_c 'echo $((cd / && ls))'
  [ "$status" -eq 2 ]
  LAB_SHELL="$OILS osh -n" run_lab_c 'echo $( (cd / && ls) )'
  [ "$status" -eq 0 ]
}

@test "OILS_HIJACK_SHEBANG runs a #!/bin/sh child under OSH" {
  ln -s "$OILS" "$BATS_TEST_TMPDIR/osh"
  printf '%s\n' '#!/bin/sh' 'echo "child=${OILS_VERSION-not-oils}"' >inner.sh
  printf '%s\n' '#!/bin/sh' "$BATS_TEST_TMPDIR/inner.sh" >outer.sh
  chmod +x inner.sh outer.sh
  LAB_SHELL="env OILS_HIJACK_SHEBANG=$BATS_TEST_TMPDIR/osh $BATS_TEST_TMPDIR/osh" run_lab "$BATS_TEST_TMPDIR/outer.sh"
  [ "$status" -eq 0 ]
  [[ $output =~ ^child=[0-9]+\.[0-9]+\.[0-9]+$ ]]
  LAB_SHELL="$BATS_TEST_TMPDIR/osh" run_lab "$BATS_TEST_TMPDIR/outer.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "child=not-oils" ]
}

@test "demo.ysh prints the documented output" {
  LAB_SHELL="$OILS ysh" run_lab "$DEMO"
  [ "$status" -eq 0 ]
  expected=$(
    cat <<'OUT'
*.nomatch

a b
c
hello world
hi world
42
status=0 code=3
notfound
{"name":"oils","nums":[1,2]}
inside=/
restored=true
OUT
  )
  [ "$output" = "$expected" ]
}
