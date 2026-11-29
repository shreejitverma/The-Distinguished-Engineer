#!/usr/bin/env bats
# Tests for ksh93-probe.sh and ksh93-demo.sh: what ksh93 adds to the POSIX shell, and who else has it.
# ksh93 releases differ (93u+ 2012-08-01 on macOS, 93u+m 1.0.10 on Debian), so ksh93 arms branch on the version.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/ksh93-probe.sh"
  DEMO="$BATS_TEST_DIRNAME/ksh93-demo.sh"
}

# is_ksh93_um: succeed when the shell under test is 93u+m (the maintained fork), not 93u+ 2012.
is_ksh93_um() {
  case $(lab_shell_version) in
    *93u+m*) return 0 ;;
    *) return 1 ;;
  esac
}

# expect_ksh93 MODE EXPECTED: ksh93 prints EXPECTED; every other shell reports UNSUPPORTED and exits 3.
expect_ksh93() {
  run_lab "$PROBE" "$1" "$BATS_TEST_TMPDIR"
  case $(lab_shell_family) in
    ksh93)
      [ "$status" -eq 0 ]
      [ "$output" = "$2" ]
      ;;
    bash | zsh | zsh-sh | yash | busybox | posh | mksh | dash)
      [ "$status" -eq 3 ]
      [ "$output" = UNSUPPORTED ]
      ;;
    *) false ;;
  esac
}

@test "enum and redirect are builtins only ksh93 has; print is a ksh-family and zsh builtin" {
  run_lab "$PROBE" gate
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    ksh93)
      if is_ksh93_um; then
        [ "$output" = $'compound=yes\nenum=yes\nredirect=yes\nprint=yes' ]
      else
        # 93u+ 2012 has compound as a predefined alias of typeset -C, which command -v does not report
        [ "$output" = $'compound=no\nenum=yes\nredirect=yes\nprint=yes' ]
      fi
      ;;
    zsh | zsh-sh | mksh) [ "$output" = $'compound=no\nenum=no\nredirect=no\nprint=yes' ] ;;
    bash | yash | busybox | posh | dash) [ "$output" = $'compound=no\nenum=no\nredirect=no\nprint=no' ] ;;
    *) false ;;
  esac
}

@test "a compound variable holds named members, takes new ones, and is copied by assignment" {
  expect_ksh93 compound $'1 2 3 9\n1 changed 2'
}

@test "typeset -T builds a type whose instances share methods but not data" {
  expect_ksh93 type '2 1'
}

@test "a nameref reaches the caller's local variable, not the global of the same name" {
  expect_ksh93 nameref $'changed\nglobal'
}

@test "function-keyword functions are statically scoped and name() functions see the caller's locals" {
  expect_ksh93 scope $'b:global\nc:a_local'
}

@test "get, set, and unset disciplines fire on read, assignment, and unset" {
  expect_ksh93 discipline $'set x=5\nread 50\nunset x'
}

@test "a lone input redirection after while is a filescan loop that fills REPLY and the positional parameters" {
  expect_ksh93 filescan $'[one two three] [one] [two] [3]\n[four five] [four] [five] [2]'
}

@test "a plain subshell keeps its side effects to itself and shares the main shell process, an asynchronous one does not" {
  expect_ksh93 subshell $'x=1\nvirtual=same\nasync=differ'
}

@test "arithmetic has base#n, **, and floating point; a leading-zero literal is octal in 93u+ 2012 and decimal in 93u+m" {
  if is_ksh93_um; then
    expect_ksh93 arith $'1024 255 1295 3 3.5\nvar=11 literal=11'
  else
    expect_ksh93 arith $'1024 255 1295 3 3.5\nvar=11 literal=9'
  fi
}

@test "a killed child reports 256 plus the signal number in ksh93" {
  expect_ksh93 status 271
}

@test "set -o posix exists in 93u+m, switches braceexpand off and letoctal on, and is absent from 93u+ 2012" {
  run_lab "$PROBE" posix
  case $(lab_shell_family) in
    ksh93)
      if is_ksh93_um; then
        [ "$status" -eq 0 ]
        [ "$output" = $'a b\n{a,b}\nbraceexpand=off\nletoctal=on' ]
      else
        [ "$status" -ne 0 ]
        [[ $output == *"posix: bad option"* ]]
      fi
      ;;
    bash | zsh | zsh-sh | yash | busybox | posh | mksh | dash)
      [ "$status" -eq 3 ]
      [ "$output" = UNSUPPORTED ]
      ;;
    *) false ;;
  esac
}

@test "\${ list;} runs in the current shell in ksh93, mksh, and bash 5.3 or later, and not elsewhere" {
  run_lab "$PROBE" funsub
  [ "$status" -eq 0 ]
  local yes=$'funsub x=2 y=hi\ncomsub x=1 y=hi' no=$'UNSUPPORTED\ncomsub x=1 y=hi'
  case $(lab_shell_family) in
    ksh93 | mksh) [ "$output" = "$yes" ] ;;
    bash)
      case $(lab_shell_version) in
        5.[3-9]* | [6-9].*) [ "$output" = "$yes" ] ;;
        *) [ "$output" = "$no" ] ;;
      esac
      ;;
    zsh | zsh-sh | yash | busybox | posh | dash) [ "$output" = "$no" ] ;;
    *) false ;;
  esac
}

@test "a command substitution inside an arithmetic subscript read from a variable runs in 93u+ 2012 and bash, not in 93u+m" {
  run_lab "$PROBE" injection "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    ksh93)
      if is_ksh93_um; then
        [ "$output" = blocked ]
      else
        [ "$output" = executed ]
      fi
      ;;
    bash | zsh | zsh-sh | mksh) [ "$output" = executed ] ;;
    dash | busybox | posh) [ "$output" = NOARRAY ] ;;
    # yash 2.58.1 has arrays but does not run the command substitution in the subscript
    yash) [ "$output" = blocked ] ;;
    *) false ;;
  esac
}

@test "the demo runs its whole feature tour under ksh93 and reports UNSUPPORTED elsewhere" {
  printf 'widget 3 2.5\ngadget -4 10\nbolt 10 0.25\n' >"$BATS_TEST_TMPDIR/inventory.txt"
  run_lab "$DEMO" "$BATS_TEST_TMPDIR/inventory.txt"
  case $(lab_shell_family) in
    ksh93)
      [ "$status" -eq 0 ]
      [ "$output" = $'widget qty=3 total=7.5\ngadget qty=0 total=0\nbolt qty=10 total=2.5\nlines=3 value=9 grand=6\ndistinct=3\nfunsub: count=1 last=set from funsub' ]
      ;;
    bash | zsh | zsh-sh | yash | busybox | posh | mksh | dash)
      [ "$status" -eq 3 ]
      [ "$output" = UNSUPPORTED ]
      ;;
    *) false ;;
  esac
}
