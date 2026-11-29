#!/usr/bin/env bats
# Facts about BusyBox ash (shell/ash.c, BusyBox 1.37.0) measured through the shell under test.
# Under LAB_SHELL=busybox ash (or Alpine's sh) the busybox arms run; the other arms record how the
# rest of the matrix differs, so a failure here names the family that changed.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/ash-probe.sh"
  FAMILY=$(lab_shell_family)
}

# bash_execs_last: succeed when this bash replaces itself with the last command of a -c string.
# bash 5.1 and later do, 4.4 and older (and the macOS bash 3.2) fork; 5.0 is not asserted.
bash_execs_last() {
  case $(lab_shell_version) in
    3.* | 4.*) return 1 ;;
    5.0.*) return 2 ;;
    *) return 0 ;;
  esac
}

# squote_supported: succeed when the shell under test implements dollar-single-quote.
# dash gained it after 0.5.12 (dash git, "parser: Add dollar single quote", 2024-06-10), so dash is the one
# family whose expectation depends on the build; every other family is fixed.
squote_supported() {
  run_lab_c "v=\$'A'; [ \"\$v\" = A ]"
  [ "$status" -eq 0 ]
}

# bash_echo_style: print "<plain> <with_e>", the lengths expected from echo 'a\tb' and from echo -e 'a\tb'.
# echo decodes backslashes by default when xpg_echo is on, or in POSIX mode on the macOS bash 3.2 build;
# in POSIX mode with that default, -e is not an option and is printed (measured on bash 5.3.15 and macOS bash 3.2.57).
bash_echo_style() {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'p=0; x=0; b=0
    if [ -o posix ]; then p=1; fi
    if shopt -q xpg_echo; then x=1; fi
    case $BASH_VERSION in 3.*) b=1 ;; esac
    plain=4; with_e=3
    if [ "$x" = 1 ] || { [ "$p" = 1 ] && [ "$b" = 1 ]; }; then plain=3; fi
    if [ "$p" = 1 ] && { [ "$x" = 1 ] || [ "$b" = 1 ]; }; then with_e=6; fi
    echo "$plain $with_e"'
  [ "$status" -eq 0 ]
  printf '%s\n' "$output"
}

@test "dollar-single-quote decodes in ash, and a shell without it keeps a literal dollar" {
  squote_supported || supported=no
  supported=${supported-yes}
  run_lab "$PROBE" squote
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2016 # a literal dollar sign before a quoted word is the expected output
  literal='$A\x41\102'
  case $FAMILY in
    busybox | bash | zsh | zsh-sh | yash | mksh | ksh93)
      want_supported=yes
      want=AAB
      ;;
    posh)
      want_supported=no
      want=$literal
      ;;
    dash)
      want_supported=$supported
      if [ "$supported" = yes ]; then want=AAB; else want=$literal; fi
      ;;
    *) false ;;
  esac
  [ "$supported" = "$want_supported" ]
  [ "$output" = "$want" ]
}

@test "ash does not decode backslash-e in dollar-single-quote and keeps both characters" {
  squote_supported || supported=no
  supported=${supported-yes}
  run_lab "$PROBE" squote-esc
  [ "$status" -eq 0 ]
  # 1 = decoded to one byte, 2 = the backslash is kept, 3 = the dollar is literal and the word is $ plus backslash-e
  case $FAMILY in
    busybox) want=2 ;;
    bash | zsh | zsh-sh | yash | mksh | ksh93) want=1 ;;
    posh) want=3 ;;
    dash) if [ "$supported" = yes ]; then want=1; else want=3; fi ;;
    *) false ;;
  esac
  [ "$output" = "$want" ]
}

@test "ash drops a NUL escape in dollar-single-quote but keeps the character after it" {
  squote_supported || supported=no
  supported=${supported-yes}
  run_lab "$PROBE" squote-nul
  [ "$status" -eq 0 ]
  # a$'b\0c'd is 4 characters in ash (abcd), 3 where \0 discards through the next character (abd),
  # 5 in native zsh (the NUL is kept in the value), and 7 where $ stays literal (a$b\0cd).
  case $FAMILY in
    busybox) want=4 ;;
    bash | zsh-sh | yash | mksh | ksh93) want=3 ;;
    zsh) want=5 ;;
    posh) want=7 ;;
    dash) if [ "$supported" = yes ]; then want=3; else want=7; fi ;;
    *) false ;;
  esac
  [ "$output" = "$want" ]
}

@test "ash echo leaves backslash sequences alone unless -e is given" {
  run_lab "$PROBE" echo-len
  [ "$status" -eq 0 ]
  plain=$output
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'v=$(echo -e "a\tb"); echo "${#v}"'
  [ "$status" -eq 0 ]
  with_e=$output
  # plain is the length of echo 'a\tb' (3 = escape decoded, 4 = left alone); with_e is that of echo -e "a\tb"
  # (3 = -e honoured, 6 = "-e " printed as an operand and the tab decoded).
  got="$plain $with_e"
  case $FAMILY in
    busybox | zsh-sh) want="4 3" ;;
    zsh | mksh) want="3 3" ;;
    dash | yash | posh) want="3 6" ;;
    bash) want=$(bash_echo_style) ;;
    ksh93)
      # ksh93 echo leaves backslashes alone on both builds measured (macOS ksh93u+ 2012 and Debian's
      # ksh93u+m 1.0.10, which also honours -e); -e is not asserted because the macOS build was not probed
      got=$plain
      want=4
      ;;
    *) false ;;
  esac
  [ "$got" = "$want" ]
}

@test "the last command of a -c string replaces the shell in ash and forks in mksh" {
  squote_supported || supported=no
  supported=${supported-yes}
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'echo $$; /bin/sh -c "echo \$PPID"'
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  if [ "${lines[0]}" = "${lines[1]}" ]; then
    forked=yes
  else
    forked=no
  fi
  # dash: the matrix measured a fork in Debian's 0.5.12 and an exec in Homebrew's 0.5.13.5; the shell has no
  # version variable, so the build that lacks dollar-single-quote (0.5.12) stands for the forking one.
  case $FAMILY in
    busybox | zsh | zsh-sh | yash | ksh93) want=no ;;
    mksh | posh) want=yes ;;
    dash) if [ "$supported" = yes ]; then want=no; else want=yes; fi ;;
    bash)
      rc=0
      bash_execs_last || rc=$?
      case $rc in
        0) want=no ;;
        1) want=yes ;;
        2) want=$forked ;; # bash 5.0 is not asserted
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
  [ "$forked" = "$want" ]
}

@test "a non-empty EXIT trap keeps ash alive after the last command so every shell forks" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'trap : EXIT; echo $$; /bin/sh -c "echo \$PPID"'
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = "${lines[1]}" ]
}

@test "double brackets in ash glob a quoted pattern, unlike bash, and are absent from dash" {
  run_lab "$PROBE" dbracket-q
  [ "$status" -eq 0 ]
  case $FAMILY in
    busybox) [ "$output" = 0 ] ;;
    bash | zsh | zsh-sh | mksh | ksh93 | yash) [ "$output" = 1 ] ;;
    dash | posh) [ "$output" = 127 ] ;;
    *) false ;;
  esac
}

@test "double brackets in ash word-split an empty operand away so -n of nothing is true" {
  run_lab "$PROBE" dbracket-n
  [ "$status" -eq 0 ]
  case $FAMILY in
    busybox) [ "$output" = 0 ] ;;
    bash | zsh | zsh-sh | mksh | ksh93 | yash) [ "$output" = 1 ] ;;
    dash | posh) [ "$output" = 127 ] ;;
    *) false ;;
  esac
}

@test "every ash pipeline stage runs in a forked process so read in the last stage is lost" {
  run_lab "$PROBE" pipe-read
  [ "$status" -eq 0 ]
  case $FAMILY in
    busybox | dash | bash | zsh-sh | yash | posh | mksh) [ "$output" = unset ] ;;
    zsh | ksh93) [ "$output" = x ] ;;
    *) false ;;
  esac
}

@test "a file that execve rejects with ENOEXEC runs as a script in the shell itself, not in SHELL" {
  # shellcheck disable=SC2016 # the expansion belongs to the script under test
  printf 'echo ran "${0##*/}"\n' >"$BATS_TEST_TMPDIR/noshebang"
  chmod +x "$BATS_TEST_TMPDIR/noshebang"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'SHELL=/bin/false "$1"; echo "status:$?"' lab "$BATS_TEST_TMPDIR/noshebang"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'ran noshebang\nstatus:0')" ]
}
