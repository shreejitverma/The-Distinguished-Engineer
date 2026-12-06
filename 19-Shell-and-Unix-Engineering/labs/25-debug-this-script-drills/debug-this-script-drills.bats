#!/usr/bin/env bats
# Tests for the Debug This Script drills: each drill is a broken script, its symptom, and the fix.
# Families measured on the macOS host: bash, zsh, zsh-sh, dash, ksh93 (see the note's Portability table).
# Families mksh, yash, busybox and posh, and dash 0.5.12, ksh93u+m and bash 5.2, were measured by hand
# in the Debian and Alpine matrix images on 2026-11-29; arms not measured there stay weaker.
# shellcheck disable=SC2016 # single-quoted code below belongs to the shell under test

setup() {
  load ../lib/lab
  D="$BATS_TEST_DIRNAME"
  cd "$BATS_TEST_TMPDIR" || return 1
}

@test "drill 1: an unquoted empty operand makes [ -n ] a one-argument test that is true" {
  run_lab "$D/d01-empty-test.sh" broken ''
  [ "$status" -eq 0 ]
  [ "$output" = set ]
  run_lab "$D/d01-empty-test.sh" fixed ''
  [ "$output" = empty ]
  run_lab "$D/d01-empty-test.sh" fixed value
  [ "$output" = set ]
}

@test "drill 2: a counter changed in the last pipeline stage is lost unless the shell runs that stage in place" {
  fam=$(lab_shell_family)
  run_lab "$D/d02-pipeline-counter.sh" broken
  [ "$status" -eq 0 ]
  case $fam in
    zsh | ksh93) [ "$output" = 3 ] ;; # these run the last stage in the current shell
    bash | zsh-sh | dash | mksh | yash | busybox | posh) [ "$output" = 0 ] ;;
    *) false ;;
  esac
  run_lab "$D/d02-pipeline-counter.sh" fixed
  [ "$output" = 3 ]
}

@test "drill 3: set -e is ignored in a function that is the left side of ||" {
  run_lab "$D/d03-errexit-function.sh" broken
  [ "$status" -eq 0 ]
  [ "$output" = started ]
  run_lab "$D/d03-errexit-function.sh" fixed
  [ "$output" = failed ]
}

@test "drill 4: export V=\$(cmd) reports the status of export, not of cmd" {
  run_lab "$D/d04-masked-status.sh" broken
  [ "$output" = 0 ]
  run_lab "$D/d04-masked-status.sh" fixed
  [ "$output" = 1 ]
}

@test "drill 5: read without -r eats backslashes and read without IFS= trims blanks" {
  printf '  C:\\temp\\new  \n' >in.txt
  run_lab "$D/d05-read-backslash.sh" broken in.txt
  [ "$output" = '[C:tempnew]' ]
  run_lab "$D/d05-read-backslash.sh" fixed in.txt
  [ "$output" = '[  C:\temp\new  ]' ]
}

@test "drill 6: -e does not reach a command substitution in bash outside POSIX mode" {
  fam=$(lab_shell_family)
  run_lab "$D/d06-errexit-substitution.sh" plain
  [ "$status" -eq 0 ]
  case $fam in
    bash)
      run_lab_c '[ -o posix ] && echo posix || echo native'
      mode=$output
      run_lab "$D/d06-errexit-substitution.sh" plain
      case $mode in
        posix) [ "$output" = two ] ;;
        native) [ "$output" = 'one two' ] ;;
        *) false ;;
      esac
      ;;
    busybox) [ "$output" = 'one two' ] ;; # BusyBox 1.37.0 ash also clears -e in command substitutions
    zsh | zsh-sh | dash | ksh93 | mksh | yash | posh) [ "$output" = two ] ;;
    *) false ;;
  esac
  run_lab "$D/d06-errexit-substitution.sh" chained
  [ "$output" = caught ]
}

@test "drill 7: a CRLF script fails at exec because the interpreter is named /bin/sh plus CR" {
  fam=$(lab_shell_family)
  printf '#!/bin/sh\r\necho hi\r\n' >crlf.sh
  chmod +x crlf.sh
  run_lab_c '"$1"' x "$PWD/crlf.sh"
  case $fam in
    bash)
      # bash 5.2 reports ENOENT from execve as "cannot execute: required file not found" (127);
      # the releases before and after it look for a #! line and report "bad interpreter" (126).
      # Measured: 3.2.57, 4.4.23, 5.1.16, 5.3.20 on Linux and 3.2.57, 5.3.15 on macOS give 126;
      # 5.2.37 on Linux gives 127.
      case $(lab_shell_version) in
        5.2.*) [ "$status" -eq 127 ] ;;
        *) [ "$status" -eq 126 ] ;;
      esac
      ;;
    zsh | zsh-sh | dash | ksh93 | yash | busybox) [ "$status" -eq 127 ] ;;
    mksh) [ "$status" -eq 126 ] ;;
    posh) [ "$status" -ne 0 ] ;; # posh 0.14.1 reports "No such file or directory" with status 1
    *) false ;;
  esac
  [ "$output" != hi ] # the script body never ran
  tr -d '\r' <crlf.sh >lf.sh
  chmod +x lf.sh
  run_lab_c '"$1"' x "$PWD/lf.sh"
  [ "$status" -eq 0 ]
  [ "$output" = hi ]
}

@test "drill 7: run as an argument, the CR rides along as the last byte of the last word" {
  printf 'echo hi\r\n' >crlf-body.sh
  run_lab crlf-body.sh
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'hi\r')" ]
}

@test "drill 8: PS4 with LINENO names the script line of each traced command" {
  fam=$(lab_shell_family)
  run_lab "$D/d08-xtrace-ps4.sh"
  [ "$status" -eq 0 ]
  case $fam in
    bash | ksh93 | yash | busybox)
      [ "$output" = "+ 8: x=1
+ 9: y=2
+ 10: echo 2
2" ]
      ;;
    dash)
      # Debian's dash 0.5.12 leaves LINENO empty; Homebrew's dash 0.5.13.5 sets it
      run_lab_c 'echo "${LINENO-}"'
      if [ -n "$output" ]; then n8=8 n9=9 n10=10; else n8='' n9='' n10=''; fi
      run_lab "$D/d08-xtrace-ps4.sh"
      [ "$output" = "+ $n8: x=1
+ $n9: y=2
+ $n10: echo 2
2" ]
      ;;
    zsh-sh | mksh)
      # zsh in sh emulation and mksh print a space after each traced assignment
      expect=$(printf "+ 8: x=1 \n+ 9: y=2 \n+ 10: echo 2\n2")
      [ "$output" = "$expect" ]
      ;;
    zsh)
      # native zsh does not expand parameters in PS4 without PROMPT_SUBST
      expect=$(printf "+ \${LINENO}: x=1 \n+ \${LINENO}: y=2 \n+ \${LINENO}: echo 2\n2")
      [ "$output" = "$expect" ]
      ;;
    posh)
      case $output in
        *x=1*) ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "drill 8: the trace goes to standard error, so standard output stays clean" {
  run_lab_c '. "$1" 2>/dev/null' x "$D/d08-xtrace-ps4.sh"
  [ "$status" -eq 0 ]
  [ "$output" = 2 ]
}

@test "drill 8: BASH_XTRACEFD sends the trace to a file descriptor in current bash but not in bash 3.2" {
  fam=$(lab_shell_family)
  ver=$(lab_shell_version)
  run_lab_c 'exec 3>"$1"; BASH_XTRACEFD=3; set -x; echo hi' x "$PWD/trace.out"
  [ "$status" -eq 0 ]
  traced=$(cat trace.out)
  honoured=no
  case $fam in
    bash)
      case $ver in
        3.*) ;;
        *) honoured=yes ;;
      esac
      ;;
    busybox) honoured=yes ;; # BusyBox 1.37.0 ash implements BASH_XTRACEFD
    *) ;;
  esac
  case $honoured in
    yes)
      [ "$output" = hi ]
      [ "$traced" = '+ echo hi' ]
      ;;
    no)
      case $output in
        *"echo hi"*) ;;
        *) false ;;
      esac
      [ -z "$traced" ]
      ;;
    *) false ;;
  esac
}

@test "drill 9: a syntax error at the end of a file still lets the earlier commands run, and -n runs nothing" {
  fam=$(lab_shell_family)
  printf ': >"$1"\nif [ -n "$2" ]; then\n  echo set\n' >nofi.sh
  run_lab nofi.sh ran.marker x
  [ "$status" -ne 0 ]
  case $fam in
    bash | zsh | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh) [ -e ran.marker ] ;;
    *) false ;;
  esac
  run_lab -n nofi.sh checked.marker x
  [ "$status" -ne 0 ]
  [ ! -e checked.marker ]
  printf ': >"$1"\nif [ -n "$2" ]; then\n  echo set\nfi\n' >withfi.sh
  run_lab -n withfi.sh checked.marker x
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e checked.marker ]
  run_lab withfi.sh real.marker x
  [ "$status" -eq 0 ]
  [ "$output" = set ]
  [ -e real.marker ]
}

@test "drill 10: an unchecked cd that fails makes the next command act on the current directory" {
  mkdir cwd target
  : >cwd/b.tmp
  : >target/a.tmp
  cd cwd || return 1
  run_lab "$D/d10-cd-failure.sh" broken "$BATS_TEST_TMPDIR/nonexistent"
  [ "$status" -eq 0 ] # the script reports success while it deleted the wrong file
  [ ! -e b.tmp ]
  : >b.tmp
  run_lab "$D/d10-cd-failure.sh" fixed "$BATS_TEST_TMPDIR/nonexistent"
  [ "$status" -eq 1 ]
  [ -e b.tmp ]
  run_lab "$D/d10-cd-failure.sh" fixed "$BATS_TEST_TMPDIR/target"
  [ "$status" -eq 0 ]
  [ ! -e ../target/a.tmp ]
  [ -e b.tmp ]
}

@test "drill 11: a zero-padded number is octal in POSIX arithmetic, decimal in zsh and ksh93" {
  fam=$(lab_shell_family)
  run_lab "$D/d11-leading-zero.sh" broken 010
  case $fam in
    bash | dash | zsh-sh) [ "$status" -eq 0 ] && [ "$output" = 9 ] ;;
    zsh | ksh93) [ "$status" -eq 0 ] && [ "$output" = 11 ] ;;
    mksh | yash | busybox | posh) [ "$status" -eq 0 ] && { [ "$output" = 9 ] || [ "$output" = 11 ]; } ;;
    *) false ;;
  esac
  run_lab "$D/d11-leading-zero.sh" broken 08
  case $fam in
    bash | dash | zsh-sh) [ "$status" -ne 0 ] ;; # 8 is not an octal digit
    zsh | ksh93) [ "$status" -eq 0 ] && [ "$output" = 9 ] ;;
    mksh | yash | busybox | posh) { [ "$status" -eq 0 ] && [ "$output" = 9 ]; } || [ "$status" -ne 0 ] ;;
    *) false ;;
  esac
  run_lab "$D/d11-leading-zero.sh" fixed 08
  [ "$status" -eq 0 ]
  [ "$output" = 9 ]
  run_lab "$D/d11-leading-zero.sh" fixed 010
  [ "$output" = 11 ]
  run_lab "$D/d11-leading-zero.sh" fixed 00
  [ "$output" = 1 ]
}

@test "drill 12: a glob that matches nothing stays literal, except in native zsh where it aborts" {
  fam=$(lab_shell_family)
  mkdir empty full
  : >full/a.log
  : >full/b.log
  run_lab "$D/d12-glob-nomatch.sh" broken empty
  case $fam in
    zsh)
      [ "$status" -ne 0 ]
      case $output in
        *"no matches found"*) ;;
        *) false ;;
      esac
      ;;
    bash | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh)
      [ "$status" -eq 0 ]
      [ "$output" = '<*.log>' ]
      ;;
    *) false ;;
  esac
  run_lab "$D/d12-glob-nomatch.sh" fixed empty
  case $fam in
    zsh) [ "$status" -ne 0 ] ;; # the [ -e ] guard never runs: zsh fails before the loop
    bash | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh)
      [ "$status" -eq 0 ]
      [ -z "$output" ]
      ;;
    *) false ;;
  esac
  run_lab "$D/d12-glob-nomatch.sh" fixed full
  [ "$output" = '<a.log>
<b.log>' ]
}

@test "drill 13: a last line without a newline is dropped by while read" {
  printf 'a\nb' >nonl.txt
  run_lab "$D/d13-last-line.sh" broken nonl.txt
  [ "$output" = 'got:a' ]
  run_lab "$D/d13-last-line.sh" fixed nonl.txt
  [ "$output" = 'got:a
got:b' ]
  printf 'a\nb\n' >nl.txt
  run_lab "$D/d13-last-line.sh" fixed nl.txt
  [ "$output" = 'got:a
got:b' ]
}

@test "drill 14: a pipeline reports its last stage unless pipefail is on and the shell has it" {
  # The expectation comes from what each shell is known to support, not from asking the shell.
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | ksh93 | mksh | yash | busybox) pipefail=yes ;;
    dash) pipefail=$(lab_dash_pipefail) ;; # Debian backported it; upstream has it from 0.5.13
    posh) pipefail=no ;;
    *) false ;;
  esac
  if [ "$pipefail" = yes ]; then
    expect='status=1 pipefail=yes'
  else
    expect='status=0 pipefail=no'
  fi
  run_lab "$D/d14-pipefail.sh" broken
  [ "$output" = 'status=0' ]
  run_lab "$D/d14-pipefail.sh" fixed
  [ "$status" -eq 0 ]
  [ "$output" = "$expect" ]
}

@test "drill 15: a misspelled variable expands to nothing, and \${var:?} turns that into a fatal error" {
  run_lab "$D/d15-unset-variable.sh" broken
  [ "$status" -eq 0 ]
  [ "$output" = 'would remove /obj' ]
  run_lab "$D/d15-unset-variable.sh" guarded
  [ "$status" -ne 0 ]
  case $output in
    *BUILD_DR*) ;;
    *) false ;;
  esac
  case $output in
    *"would remove"*) false ;;
    *) ;;
  esac
}

@test "drill 16: a bashism in a sh script is an error in some shells and silent success in others" {
  fam=$(lab_shell_family)
  run_lab_c '[ a == a ]'
  case $fam in
    bash | zsh-sh | ksh93) [ "$status" -eq 0 ] ;;
    dash) [ "$status" -eq 2 ] ;; # "unexpected operator"
    zsh) [ "$status" -eq 1 ] ;;  # a word that starts with == is an equals expansion in native zsh
    mksh | yash | busybox | posh) [ "$status" -eq 0 ] || [ "$status" -eq 2 ] ;;
    *) false ;;
  esac
  run_lab_c '[[ a = a ]]'
  case $fam in
    bash | zsh | zsh-sh | ksh93) [ "$status" -eq 0 ] ;;
    dash)
      # dash has no [[, so it searches PATH: Alpine's BusyBox installs a [[ applet there
      # (/usr/bin/[[), which succeeds, and elsewhere the search fails with "[[: not found".
      if type -P '[[' >/dev/null; then
        [ "$status" -eq 0 ]
      else
        [ "$status" -eq 127 ]
      fi
      ;;
    mksh | yash | busybox | posh) [ "$status" -eq 0 ] || [ "$status" -eq 127 ] ;;
    *) false ;;
  esac
}
