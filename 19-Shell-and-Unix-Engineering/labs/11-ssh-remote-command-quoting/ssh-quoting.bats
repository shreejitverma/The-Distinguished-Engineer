#!/usr/bin/env bats
# Tests for the two string-handling steps of `ssh HOST COMMAND...`, modelled by fakessh.sh:
# the client joins its arguments with single spaces, and the server hands the one resulting
# string to the login shell as `SHELL -c STRING`. Every test runs code under the shell under
# test (LAB_SHELL), which plays both the local shell and the remote login shell.

setup() {
  load ../lib/lab
  LAB=$BATS_TEST_DIRNAME
  FAKESSH=$LAB/fakessh.sh
  SHOWARGS=$LAB/showargs.sh
  PRINTARG=$LAB/printarg.sh
  SQ=$LAB/sq.sh
  REMOTE_SH=${LAB_SHELL:-sh}
  export LAB FAKESSH SHOWARGS PRINTARG SQ REMOTE_SH
}

@test "ssh joins its arguments with single spaces, so one quoted argument becomes two remote words" {
  run_lab "$FAKESSH" host "$SHOWARGS" 'a b' c </dev/null
  [ "$status" -eq 0 ]
  [ "$output" = "3 args: <a> <b> <c>" ]
}

@test "an empty argument vanishes on the remote side" {
  run_lab "$FAKESSH" host "$SHOWARGS" '' x </dev/null
  [ "$status" -eq 0 ]
  [ "$output" = "1 args: <x>" ]
}

@test "quotes inside one local argument survive the join and are consumed by the remote shell" {
  run_lab "$FAKESSH" host "$SHOWARGS" "'a b'" c </dev/null
  [ "$status" -eq 0 ]
  [ "$output" = "2 args: <a b> <c>" ]
}

@test "the exit status of the remote command is the exit status of the client" {
  run_lab "$FAKESSH" host 'exit 7' </dev/null
  [ "$status" -eq 7 ]
}

@test "single quotes make the remote shell expand, double quotes make the local shell expand" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'LAB_SIDE=local; export LAB_SIDE
    "$FAKESSH" host '\''echo "[$LAB_SIDE]"'\'' </dev/null
    "$FAKESSH" host "echo \"[$LAB_SIDE]\"" </dev/null'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '[remote]\n[local]')" ]
}

@test "sq_quote wraps a word in single quotes and rewrites each embedded single quote as '\\''" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '. "$SQ"
    printf "%s\n" "$(sq_quote "a b")" "$(sq_quote "")" "$(sq_quote "it'\''s")" "$(sq_quote "'\'''\''")"'
  [ "$status" -eq 0 ]
  expected="$(printf '%s\n' "'a b'" "''" "'it'\\''s'" "''\\'''\\'''")"
  [ "$output" = "$expected" ]
}

@test "sq_cmd builds a command line that one shell splits back into the original words" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '. "$SQ"
    "$FAKESSH" host "$(sq_cmd "$SHOWARGS" "a b" "" "it'\''s" "\$HOME" "*" "x;y")" </dev/null'
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2016 # literal text with a dollar sign, not an expansion
  [ "$output" = "$(printf '%s' '6 args: <a b> <> <it'\''s> <$HOME> <*> <x;y>')" ]
}

@test "quoting with sq_quote round-trips every hostile string, and pasting the value in breaks most of them" {
  run_lab "$LAB/roundtrip.sh" "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  expected="plain quoted=ok naive=ok
space quoted=ok naive=BAD
empty quoted=ok naive=BAD
squote quoted=ok naive=BAD
three-squotes quoted=ok naive=BAD
dquote quoted=ok naive=BAD
semicolon quoted=ok naive=BAD
dollar-paren quoted=ok naive=BAD
backtick quoted=ok naive=BAD
backslash quoted=ok naive=BAD
hash quoted=ok naive=BAD
tilde quoted=ok naive=BAD
bang quoted=ok naive=ok
dash-n quoted=ok naive=ok
leading-space quoted=ok naive=BAD
tab quoted=ok naive=BAD
newline quoted=ok naive=BAD
trailing-newline quoted=ok naive=BAD
star quoted=ok naive=BAD
redirect quoted=ok naive=BAD"
  [ "$output" = "$expected" ]
}

@test "a newline in an argument is a command separator on the remote side" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '"$FAKESSH" host "$PRINTARG" "a
b" 2>/dev/null </dev/null; s=$?; echo; echo "status=$s"'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'a\nstatus=127')" ]
}

@test "two hops need two levels of quoting: one level splits the argument at the second hop" {
  run_lab "$LAB/nested.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'once: 3 args: <a> <b> <c>\ntwice: 2 args: <a b> <c>')" ]
}

@test "ssh without -n drains the standard input of a while-read loop, and -n keeps it" {
  printf 'h1\nh2\nh3\n' >"$BATS_TEST_TMPDIR/list"
  export LIST=$BATS_TEST_TMPDIR/list
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'while read -r h; do echo "host=$h"; "$FAKESSH" "$h" true; done <"$LIST"'
  [ "$status" -eq 0 ]
  [ "$output" = "host=h1" ]
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'while read -r h; do echo "host=$h"; "$FAKESSH" -n "$h" true; done <"$LIST"'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'host=h1\nhost=h2\nhost=h3')" ]
}

@test "an unquoted here-document is expanded locally, a quoted one by the remote shell" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'LAB_SIDE=local; export LAB_SIDE
    "$FAKESSH" host sh -s <<EOT
echo "unquoted: $LAB_SIDE"
EOT
    "$FAKESSH" host sh -s <<'\''EOT'\''
echo "quoted: $LAB_SIDE"
EOT'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'unquoted: local\nquoted: remote')" ]
}

@test "arguments of sh -s are re-split by the join unless quoted, and a script on stdin carries no quoting at all" {
  # shellcheck disable=SC2016 # literal text with a dollar sign, not an expansion
  printf '%s\n' 'for a in "$@"; do printf "<%s>" "$a"; done' 'echo' >"$BATS_TEST_TMPDIR/body"
  export BODY=$BATS_TEST_TMPDIR/body
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '. "$SQ"
    "$FAKESSH" host sh -s -- "x y" z <"$BODY"
    "$FAKESSH" host "$(sq_cmd sh -s -- "x y" z)" <"$BODY"'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '<x><y><z>\n<x y><z>')" ]
}

@test "NUL-delimited stdin and xargs -0 carry arguments with no remote quoting at all" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'printf "%s\000" "a b" "it'\''s" "\$x" "*" "x;y" | "$FAKESSH" host "xargs -0 $SHOWARGS"'
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2016 # literal text with a dollar sign, not an expansion
  [ "$output" = '5 args: <a b> <it'\''s> <$x> <*> <x;y>' ]
}

@test "dollar-single-quotes in a remote command work only if the remote shell implements them" {
  run_lab "$FAKESSH" host "$PRINTARG \$'a\\nb'" </dev/null
  got=$output
  st=$status
  [ "$st" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | yash | busybox | mksh | ksh93)
      [ "$got" = "$(printf 'a\nb')" ]
      ;;
    posh)
      # posh 0.14.1 leaves a literal $ before the single-quoted text
      # shellcheck disable=SC2016 # literal text with a dollar sign, not an expansion
      [ "$got" = "$(printf '%s' '$a\nb')" ]
      ;;
    dash)
      # dash 0.5.12 has no dollar-single-quotes (a literal $ stays before the quoted text); a newer dash
      # may have them, so ask the same shell directly which of the two it is.
      run_lab_c 'printf %s $'\''A'\'''
      if [ "$output" = A ]; then
        [ "$got" = "$(printf 'a\nb')" ]
      else
        # shellcheck disable=SC2016 # literal text with a dollar sign, not an expansion
        [ "$output" = "$(printf '%s' '$A')" ]
        # shellcheck disable=SC2016 # literal text with a dollar sign, not an expansion
        [ "$got" = "$(printf '%s' '$a\nb')" ]
      fi
      ;;
    *) false ;;
  esac
}
