#!/usr/bin/env bats
# Tests for mksh-probe.sh: what mksh does differently from POSIX sh and from bash.
# Where only mksh has a behavior, mksh must print the exact expected text and every other family must not.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/mksh-probe.sh"
}

# expect_mksh_only EXPECTED: mksh's captured output is exactly EXPECTED; no other family's is.
expect_mksh_only() {
  case $(lab_shell_family) in
    mksh) [ "$output" = "$1" ] ;;
    bash | zsh | zsh-sh | yash | busybox | posh | ksh93 | dash) [ "$output" != "$1" ] ;;
    *) false ;;
  esac
}

# expect_mksh_diagnostic TEXT: mksh's captured output contains TEXT and the probe reports rc=1; others lack TEXT.
expect_mksh_diagnostic() {
  case $(lab_shell_family) in
    mksh)
      [[ $output == *"$1"* ]]
      [[ $output == *$'\nrc=1' ]]
      ;;
    bash | zsh | zsh-sh | yash | busybox | posh | ksh93 | dash) [[ $output != *"$1"* ]] ;;
    *) false ;;
  esac
}

@test "KSH_VERSION identifies the MirBSD Korn shell" {
  # shellcheck disable=SC2016 # expand the variables in the shell under test
  run_lab_c 'echo "$KSH_VERSION"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    mksh) [[ $output == "@(#)MIRBSD KSH R"[0-9]*" 20"* ]] ;;
    bash | zsh | zsh-sh | yash | busybox | posh | ksh93 | dash) [[ $output != *MIRBSD* ]] ;;
    *) false ;;
  esac
}

@test "arithmetic is 32-bit with silent wraparound in mksh" {
  run_lab "$PROBE" arith
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    mksh) [ "$output" = "-2147483648 1" ] ;;
    bash | zsh | zsh-sh | yash | busybox | posh | ksh93 | dash)
      [ "$output" = "2147483648 4294967296" ]
      ;;
    *) false ;;
  esac
}

@test "a leading # makes an expression unsigned and ^> rotates right" {
  run_lab "$PROBE" unsigned
  expect_mksh_only "4294967295 2147483648"
}

@test "IFS from the environment is ignored at startup, except in posh" {
  lab_shell_words
  run_lab "$PROBE" ifs "${LAB_SHELL_WORDS[@]}"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    posh) [ "$output" = 2 ] ;;
    mksh | bash | zsh | zsh-sh | yash | busybox | ksh93 | dash) [ "$output" = 1 ] ;;
    *) false ;;
  esac
}

@test "an integer parameter does not trust an imported string until it is re-assigned" {
  lab_shell_words
  run_lab "$PROBE" envint "${LAB_SHELL_WORDS[@]}"
  case $(lab_shell_family) in
    mksh)
      case $(lab_shell_version) in
        # Alpine's R59 2020/10/31 predates the vtypeset guard and evaluates the imported 1+1 (shell matrix).
        *" R59 2020/"*) [ "$output" = "[2] [2]" ] ;;
        *) [ "$output" = "[0] [2]" ] ;;
      esac
      ;;
    bash | zsh | zsh-sh | yash | busybox | posh | ksh93 | dash) [ "$output" != "[0] [2]" ] ;;
    *) false ;;
  esac
}

@test "arithmetic on an imported variable runs a command substitution in its subscript" {
  lab_shell_words
  run_lab "$PROBE" arithsub "$BATS_TEST_TMPDIR" "${LAB_SHELL_WORDS[@]}"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    mksh | bash | posh) [ "$output" = executed ] ;;
    ksh93)
      # ksh93u+m hardened this on 2021-03-04; ksh93u+ 2012 still executes it.
      case $(lab_shell_version) in
        *93u+m*) [ "$output" = inert ] ;;
        *) [ "$output" = executed ] ;;
      esac
      ;;
    zsh | zsh-sh | yash | busybox | dash) [ "$output" = inert ] ;;
    *) false ;;
  esac
}

@test "funsub and valsub run a list in the current environment" {
  run_lab "$PROBE" subst
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    mksh) [ "$output" = "F=inner V=v" ] ;;
    bash)
      case $(lab_shell_version) in
        5.3*) [ "$output" = "F=inner V=v" ] ;;
        *) [ "$output" = "F=ERR V=ERR" ] ;;
      esac
      ;;
    zsh | zsh-sh | yash | busybox | posh | dash) [ "$output" = "F=ERR V=ERR" ] ;;
    ksh93) [ "$output" = "F=inner V=ERR" ] ;;
    *) false ;;
  esac
}

@test "there is no =~ operator: the parser rejects it" {
  run_lab "$PROBE" regex
  expect_mksh_diagnostic "unexpected operator/operand '=~'"
}

@test "there are no associative arrays: typeset -A is an unknown option" {
  run_lab "$PROBE" assoc
  expect_mksh_diagnostic "typeset: -A: unknown option"
}

@test "brace alternation works but numeric ranges do not" {
  run_lab "$PROBE" brace
  [ "$status" -eq 0 ]
  expect_mksh_only "ac bc {1..3}"
}

@test "set -o posix switches octal constants, echo escapes, and braces" {
  run_lab "$PROBE" posixmode
  expect_mksh_only "$(printf 'oct=11 echo=3 brace=a b\noct=9 echo=4 brace={a,b}')"
}

@test "unset of a function-local variable shows the outer variable again in mksh and yash" {
  run_lab "$PROBE" fscope
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    mksh | yash) [ "$output" = "[outer]" ] ;;
    bash | zsh | zsh-sh | busybox | posh | ksh93 | dash) [ "$output" != "[outer]" ] ;;
    *) false ;;
  esac
}

@test "a non-interactive shell counts octets until set -U, unless the build tracks the locale" {
  run_lab "$PROBE" utf8
  case $(lab_shell_family) in
    mksh)
      case $(lab_shell_version) in
        # Alpine's R59 2020/10/31 ignores the exported LC_ALL=C.UTF-8 and counts octets until set -U.
        *" R59 2020/"*) [ "$output" = "2 1 2" ] ;;
        # Debian's R59 2025/04/26 turns utf8-mode on when LC_ALL=C.UTF-8 is exported, and set +U still
        # turns it off (shell matrix).
        *) [ "$output" = "1 1 2" ] ;;
      esac
      ;;
    # Native zsh accepts set -U (MAIL_WARNING) and counts characters from the locale throughout.
    zsh) [ "$output" = "1 1 1" ] ;;
    # The other shells reject set -U, so the probe exits 3 before printing.
    bash | zsh-sh | yash | busybox | posh | ksh93 | dash)
      [ "$status" -eq 3 ]
      [ "$output" = "" ]
      ;;
    *) false ;;
  esac
}

@test "builtin rename is a thin wrapper around rename(2)" {
  run_lab "$PROBE" rename "$BATS_TEST_TMPDIR"
  expect_mksh_only "$(printf 'rc=0\nb-gone\nkept')"
}

@test "sh -c execs a single plain command but forks when the string needs quoting or is a list" {
  lab_shell_words
  run_lab "$PROBE" lastexec "$BATS_TEST_TMPDIR" "${LAB_SHELL_WORDS[@]}"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    mksh) [ "$output" = "unquoted=exec quoted=fork list=fork" ] ;;
    bash | zsh | zsh-sh | yash | busybox | posh | ksh93 | dash)
      [[ $output == "unquoted=exec quoted=exec "* || $output == "unquoted=fork quoted=fork "* ]]
      ;;
    *) false ;;
  esac
}

@test "every probe mode rejects an unknown mode with status 2" {
  run_lab "$PROBE" nonesuch
  [ "$status" -eq 2 ]
  [[ $output == *"usage: mksh-probe.sh MODE"* ]]
}
