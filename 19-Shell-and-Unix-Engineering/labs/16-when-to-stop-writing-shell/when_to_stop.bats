#!/usr/bin/env bats
# Tests for the structural and economic limits that tell an engineer to stop writing shell.

nl=$'\n'

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/probe.sh"
  COUNT="$BATS_TEST_DIRNAME/count_execs.sh"
}

@test "a NUL byte survives a pipe but not a variable, except in zsh" {
  run_lab "$PROBE" nul
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | dash) [ "$output" = "var=2 pipe=3" ] ;;  # the NUL is dropped and the bytes around it are joined
    zsh | zsh-sh) [ "$output" = "var=3 pipe=3" ] ;; # zsh keeps the NUL inside the variable
    ksh93 | mksh | yash | busybox | posh)
      # the shell loses the NUL, and either drops it or truncates there; both leave fewer than 3 bytes
      case $output in
        "var=1 pipe=3" | "var=2 pipe=3") ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "command substitution strips every trailing newline, so it cannot round-trip a file" {
  run_lab "$PROBE" trailing
  [ "$status" -eq 0 ]
  [ "$output" = "var=1 pipe=4" ]
}

@test "arithmetic is 32 bits wide in mksh and 64 bits elsewhere" {
  run_lab "$PROBE" add32
  case $(lab_shell_family) in
    mksh) [ "$output" = "-2147483648" ] ;;
    bash | zsh | zsh-sh | dash | ksh93 | yash | busybox | posh) [ "$output" = "2147483648" ] ;;
    *) false ;;
  esac
}

@test "only ksh93u+m returns the true value of an expression that overflows 64 bits" {
  run_lab "$PROBE" add64
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash)
      # two's-complement wraparound
      [ "$status" -eq 0 ]
      [ "$output" = "-9223372036854775808" ]
      ;;
    ksh93)
      case $(lab_shell_version) in
        *93u+m*)
          # ksh93u+m carries integer overflow into long double; formatting depends on LDBL_DIG
          # (33 digits / binary128 on aarch64 -> integer string; 18 digits / 80-bit on x86_64 -> scientific).
          case $(uname -m) in
            x86_64) [ "$output" = "9.22337203685477581e+18" ] ;;
            aarch64) [ "$output" = "9223372036854775808" ] ;;
            *) false ;;
          esac
          ;;
        *)
          [ -n "$output" ] # ksh93u+ 2012 saturates
          [ "$output" != "9223372036854775808" ]
          [ "$output" != "9.22337203685477581e+18" ]
          ;;
      esac
      ;;
    mksh | yash | busybox | posh)
      # wraps, saturates, or fails; never correct
      [ -n "$output" ]
      [ "$output" != "9223372036854775808" ]
      ;;
    *) false ;;
  esac
}

@test "arithmetic expansion rejects a decimal point except in zsh, ksh93 and yash" {
  run_lab "$PROBE" float
  case $(lab_shell_family) in
    zsh | zsh-sh | ksh93)
      [ "$status" -eq 0 ]
      [ "$output" = "1.5" ]
      ;;
    yash)
      # yash documents double arithmetic outside its POSIXly-correct mode (yash manual, Arithmetic expansion);
      # its exact output format is not measured, so assert only that the result is not integer division
      [ "$status" -eq 0 ]
      [ "$output" != "1" ]
      ;;
    bash | dash | mksh | busybox | posh)
      [ "$status" -ne 0 ]
      case $output in
        "1.5") false ;;
        *) ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "set -e is suspended in an if, an and-or list, and a pipeline stage" {
  run_lab "$PROBE" errexit
  expected=$(printf '%s\n' in-if-continued if-true and-or-continued pipe-continued)
  os=$(uname -s)
  family=$(lab_shell_family)
  version=$(lab_shell_version)
  case $os:$family:$version in
    Linux:bash:3.*)
      # Upstream bash 3.2.57 ends the failing subshell but does not exit on its status
      # (measured in the Alpine image; Apple's bash 3.2.57 on macOS does exit).
      [ "$status" -eq 0 ]
      [ "$output" = "$expected${nl}after-subshell" ]
      ;;
    *)
      # the failing subshell at the end does stop the script, so the status is not zero
      [ "$status" -ne 0 ]
      [ "$output" = "$expected" ]
      ;;
  esac
}

@test "splitting a CSV line on commas breaks a quoted field" {
  run_lab "$PROBE" csv
  [ "$status" -eq 0 ]
  [ "$output" = 'a=<1> b=<"x> c=<y",3>' ]
}

@test "indexed arrays exist in bash, zsh, ksh93, mksh and yash but not in dash, BusyBox ash or posh" {
  run_lab "$PROBE" array
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | ksh93 | mksh | yash)
      [ "$status" -eq 0 ]
      [ "$output" = "accepted" ]
      ;;
    dash | busybox | posh)
      [ "$status" -ne 0 ]
      case $output in
        *accepted*) false ;;
        *) ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "an empty variable turns rm -rf \"\$X/\"* into a glob over the root directory" {
  run_lab "$PROBE" rootglob
  [ "$status" -eq 0 ]
  # the root directory of every matrix image and of the host has more than one entry
  [ "$output" -gt 1 ]
}

@test "the :? form aborts the script before the glob runs" {
  run_lab "$PROBE" rootglob-guarded
  [ "$status" -ne 0 ]
  case $output in
    *reached*) false ;;
    *) ;;
  esac
}

@test "one expr per record starts one process per record" {
  mkdir "$BATS_TEST_TMPDIR/w"
  run_lab "$COUNT" sum-expr 200 "$BATS_TEST_TMPDIR/w"
  [ "$status" -eq 0 ]
  [ "$output" = "sum=20100 execs=200" ]
}

@test "shell arithmetic gives the same sum with no process" {
  mkdir "$BATS_TEST_TMPDIR/w"
  run_lab "$COUNT" sum-arith 200 "$BATS_TEST_TMPDIR/w"
  [ "$status" -eq 0 ]
  [ "$output" = "sum=20100 execs=0" ]
}

@test "one awk for the whole file gives the same sum with one process" {
  mkdir "$BATS_TEST_TMPDIR/w"
  run_lab "$COUNT" sum-awk 200 "$BATS_TEST_TMPDIR/w"
  [ "$status" -eq 0 ]
  [ "$output" = "sum=20100 execs=1" ]
}

@test "the process count grows with the input for expr and stays flat for awk" {
  mkdir "$BATS_TEST_TMPDIR/w"
  run_lab "$COUNT" sum-expr 50 "$BATS_TEST_TMPDIR/w"
  [ "$output" = "sum=1275 execs=50" ]
  run_lab "$COUNT" sum-awk 50 "$BATS_TEST_TMPDIR/w"
  [ "$output" = "sum=1275 execs=1" ]
}

@test "an unknown probe or counter mode is rejected" {
  run_lab "$PROBE" no-such-mode
  [ "$status" -eq 2 ]
  mkdir "$BATS_TEST_TMPDIR/w"
  run_lab "$COUNT" no-such-mode 3 "$BATS_TEST_TMPDIR/w"
  [ "$status" -eq 2 ]
}
