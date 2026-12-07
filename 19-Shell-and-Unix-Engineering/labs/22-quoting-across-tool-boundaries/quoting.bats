#!/usr/bin/env bats
# Tests for quote.sh and hop.sh: what survives each tool boundary, and what a second reparse breaks.
# The shell under test (LAB_SHELL) runs the scripts and is also the receiving shell of every hop.
# shellcheck disable=SC2016,SC1003 # single-quoted strings here are data or code for the shell under test, not expansions

setup() {
  load ../lib/lab
  [ -z "${LAB_SHELL-}" ] || export LAB_SHELL
  DIR=$BATS_TEST_DIRNAME
  SHOWARGS=$DIR/../common/showargs.sh
  HOP=$DIR/hop.sh
  QUOTE=$DIR/quote.sh
  export HOME=$BATS_TEST_TMPDIR/home
  mkdir -p "$HOME"
  # Strings that each break some reparse: spaces, quotes, expansions, globs, tilde, newlines, option-like words.
  NASTY=("plain" "a b" "a  b" "it's" "'" "''" "" '$HOME' '`echo x`' '$(echo x)' '*' '~' '\' 'a\b' '"'
    'a;b' 'a&&b' 'a|b' '#x' '!x' '-n' '{a,b}' $'a\nb' $'a\tb' $'a b\n' 'x=y' '<in' '(')
}

# direct STRING: what showargs prints when it receives STRING as one argv element, with no boundary.
direct() {
  "$SHOWARGS" "$1"
}

@test "joined: the receiving shell splits an argument that contains a space" {
  run_lab "$HOP" joined "$SHOWARGS" 'a b'
  [ "$status" -eq 0 ]
  [ "$output" = "2 args: <a> <b>" ]
}

@test "joined: shell syntax inside an argument runs on the receiving side" {
  run_lab "$HOP" joined "$SHOWARGS" 'x; echo INJECTED'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "1 args: <x>" ]
  [ "${lines[1]}" = "INJECTED" ]
}

@test "joined: a glob in an argument expands against the receiver's directory" {
  cd "$BATS_TEST_TMPDIR"
  : >a.txt
  : >b.txt
  run_lab "$HOP" joined "$SHOWARGS" '*.txt'
  [ "$output" = "2 args: <a.txt> <b.txt>" ]
  run_lab "$HOP" quoted "$SHOWARGS" '*.txt'
  [ "$output" = "1 args: <*.txt>" ]
}

@test "joined: every nasty string is changed by the reparse" {
  cd "$BATS_TEST_TMPDIR"
  : >a.txt
  : >b.txt
  local s expected
  for s in 'a b' 'a  b' "it's" "'" "''" '' '$HOME' '`echo x`' '*' '~' 'a;b' $'a\tb'; do
    expected=$(direct "$s")
    run_lab "$HOP" joined "$SHOWARGS" "$s"
    if [ "$output" = "$expected" ]; then
      echo "joined mode left <$s> unchanged"
      false
    fi
  done
}

@test "quoted: every nasty string crosses one hop unchanged" {
  cd "$BATS_TEST_TMPDIR"
  : >a.txt
  : >b.txt
  local s expected
  for s in "${NASTY[@]}"; do
    expected=$(direct "$s")
    run_lab "$HOP" quoted "$SHOWARGS" "$s"
    if [ "$output" != "$expected" ]; then
      echo "mismatch for <$s>: expected <$expected> got <$output>"
      false
    fi
  done
}

@test "quoted: a byte that is not valid UTF-8 crosses unchanged" {
  local s
  s=$(printf 'a\377b')
  local expected
  expected=$(LC_ALL=C direct "$s")
  LC_ALL=C run_lab "$HOP" quoted "$SHOWARGS" "$s"
  [ "$status" -eq 0 ]
  [ "$output" = "$expected" ]
}

@test "script: data given as argv to sh -s crosses unquoted and never executes" {
  cd "$BATS_TEST_TMPDIR"
  : >a.txt
  local s expected family
  family=$(lab_shell_family)
  if [ "$family" = posh ]; then
    # posh 0.14.1 has no -s option, so it cannot take a script on stdin and argv at once
    run_lab "$HOP" script 'p=$1; shift; "$p" "$@"' "$SHOWARGS" plain
    [ "$status" -eq 1 ]
    [[ $output == *"-s: unknown option" ]]
    return
  fi
  for s in "${NASTY[@]}" 'x; echo INJECTED'; do
    expected=$(direct "$s")
    run_lab "$HOP" script 'p=$1; shift; "$p" "$@"' "$SHOWARGS" "$s"
    if [ "$output" != "$expected" ]; then
      echo "mismatch for <$s>: expected <$expected> got <$output>"
      false
    fi
  done
}

@test "environment: a reference to a variable crosses a joined hop and the value is not reparsed" {
  cd "$BATS_TEST_TMPDIR"
  : >a.txt
  local s expected
  for s in "${NASTY[@]}" 'x; echo INJECTED'; do
    expected=$(direct "$s")
    DATA=$s run_lab "$HOP" joined "$SHOWARGS" '"$DATA"'
    if [ "$output" != "$expected" ]; then
      echo "mismatch for <$s>: expected <$expected> got <$output>"
      false
    fi
  done
}

@test "two hops: one level of quoting is not enough, two are, and quoted mode composes them" {
  local q1 q2
  q1=$("$QUOTE" 'a b')
  q2=$("$QUOTE" "$q1")
  [ "$q1" = "'a b'" ]
  run_lab "$HOP" joined "$HOP" joined "$SHOWARGS" "$q1"
  [ "$output" = "2 args: <a> <b>" ]
  run_lab "$HOP" joined "$HOP" joined "$SHOWARGS" "$q2"
  [ "$output" = "1 args: <a b>" ]
  run_lab "$HOP" quoted "$HOP" quoted "$SHOWARGS" 'a b'
  [ "$output" = "1 args: <a b>" ]
}

@test "quote.sh: a single quote becomes the four characters '\\'' and the output reads back" {
  run_lab "$QUOTE" "it's" 'a b' ''
  [ "$status" -eq 0 ]
  [ "$output" = "'it'\\''s' 'a b' ''" ]
  run_lab_c 'eval "set -- $("$1" "it'"'"'s" "a b" "")"; printf "<%s>" "$@"' sh "$QUOTE"
  [ "$status" -eq 0 ]
  [ "$output" = "<it's><a b><>" ]
}

@test "quote.sh: quoting a lone single quote grows by a factor of about three per level" {
  run_lab "$QUOTE" --lengths 4 "'"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "1 6" ]
  [ "${lines[1]}" = "2 23" ]
  [ "${lines[2]}" = "3 76" ]
  [ "${lines[3]}" = "4 237" ]
}

@test "quote.sh: even a string with no single quote triples in size per level after the first" {
  run_lab "$QUOTE" --lengths 3 'a b'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "1 5" ]
  [ "${lines[1]}" = "2 13" ]
  [ "${lines[2]}" = "3 39" ]
}

@test "sh -c: the first operand after the script is \$0, so a missing placeholder eats an argument" {
  run_lab_c 'printf "<%s>" "$0" "$@"' name 'a b' ''
  [ "$status" -eq 0 ]
  [ "$output" = "<name><a b><>" ]
  run_lab_c 'printf "<%s>" "$@"' 'a b' c
  [ "$status" -eq 0 ]
  [ "$output" = "<c>" ]
}

@test "sh -c: data passed as positional parameters is not parsed as code" {
  cd "$BATS_TEST_TMPDIR"
  run_lab_c '"$1" "$2"' sh "$SHOWARGS" 'x; echo INJECTED $(echo SUB)'
  [ "$status" -eq 0 ]
  [ "$output" = '1 args: <x; echo INJECTED $(echo SUB)>' ]
}

@test "interpolating data into the script text runs it" {
  cd "$BATS_TEST_TMPDIR"
  run_lab_c 'eval "\"\$1\" $2"' sh "$SHOWARGS" 'x; echo INJECTED'
  [ "${lines[0]}" = "1 args: <x>" ]
  [ "${lines[1]}" = "INJECTED" ]
}

@test "the first word is not the whole command: a substitution in an argument runs first" {
  cd "$BATS_TEST_TMPDIR"
  run_lab_c 'echo ok $(: >"$1")' sh "$BATS_TEST_TMPDIR/flag"
  [ "$status" -eq 0 ]
  [ "$output" = "ok" ]
  [ -e "$BATS_TEST_TMPDIR/flag" ]
}

@test "heredoc: a quoted delimiter is a quoting form, an unquoted one is not" {
  run_lab_c 'x=VALUE
cat <<'"'"'EOF'"'"'
$x `echo no` \$x
EOF
cat <<EOF
$x `echo yes` \$x
EOF
'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = '$x `echo no` \$x' ]
  [ "${lines[1]}" = 'VALUE yes $x' ]
}

@test "argv-preserving utilities do not reparse their operands" {
  local util
  for util in env nice; do
    run_lab_c '"$@"' sh "$util" "$SHOWARGS" 'a b' '' 'x;y' '$HOME'
    [ "$status" -eq 0 ]
    [ "$output" = '4 args: <a b> <> <x;y> <$HOME>' ]
  done
}

@test "xargs reads quotes and backslashes in its input, and -0 turns that off" {
  printf '%s\n' "'a b' \"c d\" e\\ f" >"$BATS_TEST_TMPDIR/in.txt"
  run_lab_c 'xargs "$1" <"$2"' sh "$SHOWARGS" "$BATS_TEST_TMPDIR/in.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "3 args: <a b> <c d> <e f>" ]
  printf 'a b\0'"'c'"'\n\0' >"$BATS_TEST_TMPDIR/in0.txt"
  run_lab_c 'xargs -0 "$1" <"$2"' sh "$SHOWARGS" "$BATS_TEST_TMPDIR/in0.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "2 args: <a b> <'c'
>" ]
}

@test "find -exec sh -c with {} as a separate operand keeps file names intact" {
  cd "$BATS_TEST_TMPDIR"
  mkdir tree
  : >"tree/a b"
  : >"tree/it's"
  run_lab_c 'find tree -type f -exec "$1" {} +' sh "$SHOWARGS"
  [ "$status" -eq 0 ]
  case $output in
    "2 args: <tree/a b> <tree/it's>" | "2 args: <tree/it's> <tree/a b>") ;;
    *) false ;;
  esac
}

@test "printf %q output is re-readable, except where a shell's own quoter has a gap" {
  local fails_code
  fails_code='fails=
for s in "$@"; do
  q=$(printf %q "$s" 2>/dev/null) || { echo unsupported; exit 0; }
  eval "set -- $q"
  if [ "$#" -ne 1 ] || [ "$1" != "$s" ]; then fails="$fails<$s>"; fi
done
echo "fails:$fails"'
  run_lab_c "$fails_code" sh "${NASTY[@]}" '~root' 'a~'
  [ "$status" -eq 0 ]
  local gnu_printf=no posh_fails
  if /usr/bin/printf --version 2>&1 | grep -q GNU; then gnu_printf=yes; fi
  posh_fails="fails:<a
b><a	b><a b
>"
  local family
  family=$(lab_shell_family)
  case $family in
    bash)
      case $(lab_shell_version) in
        3.2*) [ "$output" = "fails:<~><~root>" ] ;; # bash 3.2.57 leaves a leading tilde unquoted
        4.*) [ "$output" = "fails:" ] || [ "$output" = "fails:<~><~root>" ] ;;
        5.*) [ "$output" = "fails:" ] ;;
        *) false ;;
      esac
      ;;
    mksh | posh)
      # neither shell has a printf builtin, so the external printf decides (GNU supports %q, BusyBox does not)
      if [ "$gnu_printf" = yes ]; then
        if [ "$family" = mksh ]; then
          [ "$output" = "fails:<{a,b}>" ] # GNU leaves {a,b} unquoted and mksh brace-expands it
        else
          [ "$output" = "$posh_fails" ] # GNU emits $'\n' for a newline or tab, which posh cannot read
        fi
      else
        [ "$output" = "unsupported" ]
      fi
      ;;
    zsh | zsh-sh | ksh93) [ "$output" = "fails:" ] ;;
    yash | busybox) [ "$output" = "unsupported" ] ;;
    dash) [ "$output" = "unsupported" ] ;;
    *) false ;;
  esac
}

@test "a bash printf %q result for a newline needs \$'...', which not every shell reads" {
  local bash_form='$'"'"'a\nb'"'"''
  local sq_form
  sq_form=$("$QUOTE" $'a\nb')
  # the portable form always reads back as one argument with a real newline
  run_lab_c 'eval "set -- $1"; printf "<%s>" "$#" "$1"' sh "$sq_form"
  [ "$output" = "<1><a
b>" ]
  # the bash form reads back correctly only in a shell that supports dollar-single-quotes
  run_lab_c 'printf %s $'"'"'x'"'"'' sh
  if [ "$output" = x ]; then
    run_lab_c 'eval "set -- $1"; printf "<%s>" "$#" "$1"' sh "$bash_form"
    [ "$output" = "<1><a
b>" ]
  else
    [ "$output" = '$x' ]
    run_lab_c 'eval "set -- $1"; printf "<%s>" "$#" "$1"' sh "$bash_form"
    [ "$output" != "<1><a
b>" ]
  fi
}

@test "a 100000-byte argument crosses a quoted hop and a stdin script of over 600000 bytes runs" {
  local big size family
  big=$(awk 'BEGIN { for (i = 0; i < 100000; i++) printf "a" }')
  [ "${#big}" -eq 100000 ]
  run_lab "$HOP" quoted "$SHOWARGS" "$big"
  [ "$status" -eq 0 ]
  [ "${#output}" -eq 100010 ]
  awk 'BEGIN { for (i = 0; i < 30000; i++) print ": padding padding padding"; print "echo script-done" }' >"$BATS_TEST_TMPDIR/big.sh"
  size=$(wc -c <"$BATS_TEST_TMPDIR/big.sh")
  [ "$size" -gt 600000 ]
  family=$(lab_shell_family)
  if [ "$family" = posh ]; then
    # posh rejects -s (exit 1, "-s: unknown option"), but with no operand it reads the script from stdin
    run_lab -s <"$BATS_TEST_TMPDIR/big.sh"
    [ "$status" -eq 1 ]
    run_lab <"$BATS_TEST_TMPDIR/big.sh"
  else
    run_lab -s <"$BATS_TEST_TMPDIR/big.sh"
  fi
  [ "$status" -eq 0 ]
  [ "$output" = "script-done" ]
}
