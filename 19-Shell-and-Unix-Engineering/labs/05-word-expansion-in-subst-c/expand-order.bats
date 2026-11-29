#!/usr/bin/env bats
# Tests for expand-order.sh: the order of the word expansions and the rules each step follows.
# shellcheck disable=SC2016 # the expected values are literal text that contains dollar signs

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/expand-order.sh"
}

# expect_output EXPECTED: compare the captured output with a multi-line expected string.
expect_output() {
  if [ "$output" != "$1" ]; then
    printf 'expected:\n%s\ngot:\n%s\n' "$1" "$output" >&2
    return 1
  fi
}

@test "an expansion result is never scanned for another expansion" {
  run_lab "$PROBE" once
  [ "$status" -eq 0 ]
  expect_output '1: <$b>
2: <$(echo> <hi)>'
}

@test "tilde expansion applies to the word text and not to a parameter value" {
  HOME=/home/probe run_lab "$PROBE" tilde
  [ "$status" -eq 0 ]
  expect_output '1: <~>
1: </home/probe>
1: </home/probe/1>'
}

@test "quote removal does not remove quotes that came from a value" {
  run_lab "$PROBE" quote-removal
  [ "$status" -eq 0 ]
  expect_output "2: <\"a> <b\">
1: <'x'>
2: <a b> <c d>"
}

@test "field splitting runs before pathname expansion and glob results are not split again" {
  d="$BATS_TEST_TMPDIR/glob"
  mkdir "$d"
  run_lab "$PROBE" glob "$d"
  [ "$status" -eq 0 ]
  expect_output '3: <a.txt> <b.txt> <c d.txt>
1: <*.txt>
1: <*.txt>
1: <c d.txt>'
}

@test "an empty unquoted expansion vanishes and a quoted empty string is one field" {
  run_lab "$PROBE" empty
  [ "$status" -eq 0 ]
  expect_output '0:
1: <>
1: <>
1: <>
0:
1: <>
0:
0:
0:'
}

@test "star and at differ in quotes, join with the first IFS character, and split without it" {
  run_lab "$PROBE" at-star
  [ "$status" -eq 0 ]
  expect_output '1: <a:b:c>
3: <a> <b> <c>
3: <a> <b> <c>
1: <abc>
3: <a> <b> <c>
3: <a> <b> <c>
1: <a b c>
3: <a> <b> <c>
3: <x1> <2> <3y>
1: <x1 2 3y>
0:
1: <xy>
1: <>
1: <>'
}

@test "two adjacent double-quoted at with no positional parameters" {
  run_lab "$PROBE" at-twice
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | ksh93) [ "$output" = "0:" ] ;;
    dash) [ "$output" = "1: <>" ] ;;
    mksh | yash | posh | busybox) [ "$output" = "0:" ] || [ "$output" = "1: <>" ] ;;
    *) false ;;
  esac
}

@test "a trailing non-white IFS character does not start a field, except in zsh" {
  run_lab "$PROBE" ifs-trailing
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh | zsh-sh) expect_output '5: <> <a> <> <b> <>' ;;
    bash | dash | busybox | posh | mksh | ksh93 | yash) expect_output '4: <> <a> <> <b>' ;;
    *) false ;;
  esac
}

@test "IFS white space is trimmed and merges with one adjacent non-white delimiter" {
  run_lab "$PROBE" ifs-white
  [ "$status" -eq 0 ]
  expect_output '2: <a> <b>
3: <a> <> <b>
0:'
}

@test "IFS splits expansion results and never the literal text of a word" {
  run_lab "$PROBE" ifs-literal
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash)
      case $(lab_shell_version) in
        3.*) expect_output '1: <a:b>
2: <a> <b>
2: <a> <b>' ;;
        *) expect_output '1: <a:b>
1: <a:b>
2: <a> <b>' ;;
      esac
      ;;
    zsh | zsh-sh | dash | busybox | posh | mksh | ksh93 | yash)
      expect_output '1: <a:b>
1: <a:b>
2: <a> <b>'
      ;;
    *) false ;;
  esac
}

@test "command substitution strips trailing newlines, runs in a subshell, and reports its status" {
  run_lab "$PROBE" comsub
  [ "$status" -eq 0 ]
  expect_output '2: <1> <a>
1: <4>
1: <3>
2: <hi> <0>
1: <3>
1: <0>
2: <a> <b>
1: <a
b>'
}

@test "the word of a default-value expansion is expanded only when it is needed" {
  run_lab "$PROBE" lazy
  [ "$status" -eq 0 ]
  expect_output '1: <unset>
1: <set>
1: <unset>
1: <a b>'
}

@test "an assignment value and a case word are neither split nor globbed" {
  run_lab "$PROBE" assign
  [ "$status" -eq 0 ]
  expect_output '1: <a  b>
2: <a> <b>
matched'
}

@test "brace expansion exists only in some shells" {
  run_lab "$PROBE" brace
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | mksh | ksh93) expect_output '2: <a> <b>' ;;
    zsh | zsh-sh | dash | busybox | posh | yash) expect_output '1: <{a,b}>' ;;
    *) false ;;
  esac
}

@test "brace expansion is not applied to an expansion result, except in ksh93u+" {
  run_lab "$PROBE" brace-result
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | posh | mksh | yash) expect_output '1: <{a,b}>' ;;
    ksh93)
      case $(lab_shell_version) in
        *93u+m*) [ "$output" = '1: <{a,b}>' ] || [ "$output" = '2: <a> <b>' ] ;;
        *) expect_output '2: <a> <b>' ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "every byte survives an unquoted expansion with IFS null" {
  run_lab "$PROBE" ctl-sweep
  [ "$status" -eq 0 ]
  expect_output 'bad bytes: none'
}

@test "every byte can serve as IFS, except where the shell reserves it" {
  run_lab "$PROBE" ifs-sweep
  [ "$status" -eq 0 ]
  low=$(printf '%s\n' "$output" | sed -n 's/^low://p')
  high=$(printf '%s\n' "$output" | sed -n 's/^high://p')
  case $(lab_shell_family) in
    bash)
      case $(lab_shell_version) in
        3.*) [ "$low" = " 1 127" ] && [ "$high" = " none" ] ;;
        *) [ "$low" = " none" ] && [ "$high" = " none" ] ;;
      esac
      ;;
    dash) [ "$low" = " none" ] && [ "$high" = " all" ] ;;
    zsh | zsh-sh | ksh93) [ "$low" = " none" ] && [ "$high" = " none" ] ;;
    busybox | posh | mksh | yash) [ "$low" = " none" ] ;;
    *) false ;;
  esac
}

@test "the probe rejects an unknown mode" {
  run_lab "$PROBE" no-such-mode
  [ "$status" -eq 2 ]
}
