#!/usr/bin/env bats
# KornShell and POSIX standardization: what POSIX.2 took from ksh88, what it left out,
# which ksh behaviors sit behind a POSIX switch, and what Issue 8 (2024) added.
#
# Where a family's expectation comes from the shell's own documentation or source rather than a
# run on the machine that wrote this file, the arm says so; the matrix is the judge.

setup() {
  load ../lib/lab
  LAB_DIR=$BATS_TEST_DIRNAME
  export TMPDIR=$BATS_TEST_TMPDIR
  FAMILY=$(lab_shell_family)
  VERSION=$(lab_shell_version)
  # macOS /bin/sh is bash 3.2 started as sh, so a bash under test may already be in POSIX mode
  BASH_POSIX0=off
  if [ "$FAMILY" = bash ]; then
    lab_shell_words
    # shellcheck disable=SC2016 # the expansion belongs to the shell under test
    BASH_POSIX0=$("${LAB_SHELL_WORDS[@]}" -c 'case :$SHELLOPTS: in *:posix:*) echo on ;; *) echo off ;; esac')
  fi
}

# census_expect NAME...: the expected `lineage.sh kept-out` output when exactly the named constructs are absent.
census_expect() {
  local feature out=
  for feature in double-bracket double-paren function-keyword typeset print whence here-string substring pattern-replace array select; do
    case " $* " in
      *" $feature "*) out="$out$feature=no"$'\n' ;;
      *) out="$out$feature=ok"$'\n' ;;
    esac
  done
  printf '%s' "${out%$'\n'}"
}

@test "every construct POSIX took from ksh88 works in every shell" {
  run_lab "$LAB_DIR/lineage.sh" adopted
  [ "$status" -eq 0 ]
  want='command-substitution=ok
arithmetic-expansion=ok
suffix-removal=ok
prefix-removal=ok
string-length=ok
case-open-paren=ok
function-definition=ok
noclobber-override=ok'
  [ "$output" = "$want" ]
}

@test "non-whitespace IFS characters each delimit a field, the ksh rule POSIX 2.6.5 kept" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'IFS=:; x="a::b:"; set -- $x; printf "<%s>" "$@"; IFS=" :"; x="a : b::c"; set -- $x; printf " <%s>" "$@"; echo'
  [ "$status" -eq 0 ]
  case $FAMILY in
    zsh) [ "$output" = "<a::b:> <a : b::c>" ] ;;           # native zsh does not split unquoted parameters
    zsh-sh) [ "$output" = "<a><><b><> <a> <b> <> <c>" ] ;; # measured: sh emulation adds a trailing empty field, which 2.6.5 forbids
    bash | dash | ksh93 | mksh | yash | busybox | posh) [ "$output" = "<a><><b> <a> <b> <> <c>" ] ;;
    *) false ;;
  esac
}

@test "the KornShell constructs POSIX left out: dash has none, ksh93 has all, the rest sit between" {
  run_lab "$LAB_DIR/lineage.sh" kept-out
  [ "$status" -eq 0 ]
  # the constructs each family lacks; dash lacks all of them
  case $FAMILY in
    dash) want=$(census_expect double-bracket double-paren function-keyword typeset print whence here-string substring pattern-replace array select) ;;
    bash) want=$(census_expect print whence) ;;
    zsh | zsh-sh | ksh93) want=$(census_expect) ;;
    mksh) want=$(census_expect) ;;                                                               # mksh.1 documents each of them
    busybox) want=$(census_expect double-paren typeset print whence here-string array select) ;; # from ash.c: only the ASH_BASH_COMPAT extras
    yash | posh) want= ;;
    *) false ;;
  esac
  case $FAMILY in
    dash | bash | zsh | zsh-sh | ksh93 | mksh | busybox) [ "$output" = "$want" ] ;;
    yash | posh)
      # not measured here: assert only that the census is well formed
      [ "${#lines[@]}" -eq 11 ]
      for line in "${lines[@]}"; do
        case $line in
          *=ok | *=no) ;;
          *) false ;;
        esac
      done
      ;;
    *) false ;;
  esac
}

@test "set -o pipefail (Issue 8, defect 789) takes the rightmost failing stage when the shell has it" {
  run_lab "$LAB_DIR/issue8.sh" pipefail
  [ "$status" -eq 0 ]
  case $FAMILY in
    bash | zsh | zsh-sh | ksh93 | mksh | yash | busybox) [ "$output" = "4 3 0 0" ] ;;
    dash | posh) # present or absent depending on the release: dash 0.5.12 lacks it, 0.5.13 has it
      case $output in
        "4 3 0 0" | absent) ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
  # a shell that answers "absent" must fail the plain command, not accept and ignore it
  if [ "$output" = absent ]; then
    run_lab_c 'set -o pipefail'
    [ "$status" -ne 0 ]
  fi
}

@test "the case terminator ;& (Issue 8, defect 449) falls through to the next clause when the shell has it" {
  run_lab "$LAB_DIR/issue8.sh" fallthrough
  [ "$status" -eq 0 ]
  case $FAMILY in
    bash)
      case $VERSION in
        3.*) [ "$output" = absent ] ;; # bash gained ;& in 4.0
        *) [ "$output" = BC ] ;;
      esac
      ;;
    zsh | zsh-sh | ksh93 | mksh | yash) [ "$output" = BC ] ;;
    dash | busybox | posh) [ "$output" = absent ] ;; # busybox and posh from source and release age, not measured here
    *) false ;;
  esac
  # a shell without ;& must reject it at parse time, so nothing runs
  if [ "$output" = absent ]; then
    # the marker is computed, so the shell's echo of the offending source line cannot contain it
    # shellcheck disable=SC2016 # the expansion belongs to the shell under test
    run_lab_c 'case b in a) echo ran:$((40 + 1)) ;& b) echo ran:$((40 + 2)) ;; esac'
    [ "$status" -ne 0 ]
    [ "${output#*ran:4}" = "$output" ]
  fi
}

@test "dollar-single-quotes (Issue 8, defect 249) decode escapes when the shell has them" {
  run_lab "$LAB_DIR/issue8.sh" dollar-quote
  [ "$status" -eq 0 ]
  case $FAMILY in
    bash | zsh | zsh-sh | ksh93 | mksh | yash | busybox) [ "$output" = "3 AC" ] ;;
    dash | posh) # dash 0.5.12 and posh 0.14.1 read $'...' as a literal dollar before a quoted word
      case $output in
        "3 AC" | "5 "*) ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "a null byte in dollar-single-quotes drops the rest of the quote but not the rest of the word" {
  run_lab "$LAB_DIR/issue8.sh" nul-rule
  [ "$status" -eq 0 ]
  case $FAMILY in
    bash | zsh-sh | ksh93 | mksh | yash) [ "$output" = abd ] ;; # what Issue 8 requires
    busybox) [ "$output" = abcd ] ;;                            # BusyBox drops the null byte but keeps the next character
    zsh) [ "$output" = ab@cd ] ;;                               # native zsh keeps the null byte (shown here as @)
    dash | posh)
      case $output in
        abd | a\$b\\0cd) ;; # old dash and posh print the word literally
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "a name() function shares the caller's options in every shell (POSIX rationale C.2.9.5)" {
  run_lab "$LAB_DIR/scope.sh" posix opt
  [ "$status" -eq 0 ]
  [ "$output" = leaked ]
}

@test "ksh93 gives function-keyword functions their own scope and name() functions the global one" {
  run_lab "$LAB_DIR/scope.sh" posix var
  posix_var=$output
  run_lab "$LAB_DIR/scope.sh" keyword var
  keyword_var=$output
  run_lab "$LAB_DIR/scope.sh" keyword opt
  keyword_opt=$output
  case $FAMILY in
    ksh93)
      # typeset in a name() function reaches the global variable; in function name it stays local
      [ "$posix_var" = 6 ]
      [ "$keyword_var" = 5 ]
      [ "$keyword_opt" = restored ]
      ;;
    bash | zsh | zsh-sh)
      # typeset is local in both forms; options leak in both
      [ "$posix_var" = 5 ]
      [ "$keyword_var" = 5 ]
      [ "$keyword_opt" = leaked ]
      ;;
    mksh)
      # typeset is local in both forms; set -o options are local only in function name (mksh.1, Functions)
      [ "$posix_var" = 5 ]
      [ "$keyword_var" = 5 ]
      [ "$keyword_opt" = restored ]
      ;;
    dash)
      [ "$posix_var" = unsupported ]
      [ "$keyword_var" = unsupported ]
      [ "$keyword_opt" = unsupported ]
      ;;
    busybox | yash | posh)
      # not measured here: assert only that the shell is not ksh93
      case $posix_var in 5 | unsupported) ;; *) false ;; esac
      case $keyword_var in 5 | unsupported) ;; *) false ;; esac
      case $keyword_opt in leaked | unsupported) ;; *) false ;; esac
      ;;
    *) false ;;
  esac
}

@test "an assignment before a special built-in persists (POSIX 2.15), except in bash's default mode and native zsh" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'v=A :; echo "${v-unset}"'
  [ "$status" -eq 0 ]
  case $FAMILY in
    bash)
      if [ "$BASH_POSIX0" = on ]; then
        [ "$output" = A ]
      else
        [ "$output" = unset ]
      fi
      # shellcheck disable=SC2016 # the expansion belongs to the shell under test
      run_lab_c 'set -o posix; v=A :; echo "${v-unset}"'
      [ "$status" -eq 0 ]
      [ "$output" = A ]
      ;;
    zsh)
      [ "$output" = unset ]
      # shellcheck disable=SC2016 # the expansion belongs to the shell under test
      run_lab_c 'emulate sh; v=A :; echo "${v-unset}"'
      [ "$output" = A ]
      ;;
    zsh-sh | dash | ksh93 | mksh | yash | busybox | posh) [ "$output" = A ] ;; # mksh from mksh.1, yash, busybox and posh from the standard
    *) false ;;
  esac
}

@test "an error in a special built-in ends a non-interactive shell (POSIX 2.8.1), but not in bash's default mode or native zsh" {
  run_lab_c '. /nonexistent-lab-file-for-dot; echo survived'
  case $FAMILY in
    bash)
      if [ "$BASH_POSIX0" = on ]; then
        [ "$status" -ne 0 ]
        [ "${output#*survived}" = "$output" ]
      else
        [ "$status" -eq 0 ]
        [ "${output##*$'\n'}" = survived ]
      fi
      run_lab_c 'set -o posix; . /nonexistent-lab-file-for-dot; echo survived'
      [ "$status" -ne 0 ]
      [ "${output#*survived}" = "$output" ]
      ;;
    zsh)
      [ "$status" -eq 0 ]
      [ "${output##*$'\n'}" = survived ]
      ;;
    zsh-sh | dash | ksh93 | mksh | yash | busybox | posh) # mksh, yash, busybox and posh from the standard, not measured here
      [ "$status" -ne 0 ]
      [ "${output#*survived}" = "$output" ]
      ;;
    *) false ;;
  esac
}

@test "a leading zero is octal in POSIX arithmetic, and ksh descendants keep decimal behind a switch" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  code='x=010; echo $((x += 1))'
  run_lab_c "$code"
  [ "$status" -eq 0 ]
  case $FAMILY in
    bash | dash | zsh-sh | yash | busybox) [ "$output" = 9 ] ;; # yash and busybox from the standard, not measured here
    zsh | ksh93 | mksh) [ "$output" = 11 ] ;;
    posh)
      case $output in 9 | 11) ;; *) false ;; esac
      ;;
    *) false ;;
  esac
  case $FAMILY in
    ksh93)
      case $VERSION in
        *93u+m*)
          run_lab_c "set -o posix; $code"
          [ "$status" -eq 0 ]
          [ "$output" = 9 ]
          ;;
        *)
          run_lab_c 'set -o posix'
          [ "$status" -ne 0 ] # ksh93u+ 2012 has no posix option
          ;;
      esac
      ;;
    mksh)
      run_lab_c "set -o posix; $code"
      [ "$status" -eq 0 ]
      [ "$output" = 9 ]
      ;;
    zsh)
      run_lab_c "emulate sh; $code"
      [ "$status" -eq 0 ]
      [ "$output" = 9 ]
      ;;
    bash | dash | zsh-sh | yash | busybox | posh) ;; # no switch needed or none documented
    *) false ;;
  esac
}

@test "the program name picks the personality: sh is POSIX mode for bash and ksh93u+m, sh emulation for zsh" {
  lab_shell_words
  exe=$(command -v "${LAB_SHELL_WORDS[0]}")
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  ln -s "$exe" "$BATS_TEST_TMPDIR/bin/sh"
  # a symlink named sh to the shell binary; the arguments the matrix passes (such as --emulate sh) are not repeated
  run "$BATS_TEST_TMPDIR/bin/sh" -c 'if [ -o posix ]; then echo posix-on; else echo posix-off; fi'
  posix_state=$output
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run "$BATS_TEST_TMPDIR/bin/sh" -c 'case ${ZSH_VERSION-} in ?*) emulate ;; *) echo not-zsh ;; esac'
  zsh_state=$output
  case $FAMILY in
    bash)
      [ "$posix_state" = posix-on ]
      ;;
    zsh | zsh-sh)
      [ "$zsh_state" = sh ]
      ;;
    ksh93)
      case $VERSION in
        *93u+m*) [ "$posix_state" = posix-on ] ;;
        *) [ "$posix_state" = posix-off ] ;;
      esac
      ;;
    dash | mksh | yash | busybox | posh)
      # no argv[0] personality asserted here; the symlinked shell must at least run (mksh enables POSIX mode only if built that way)
      run "$BATS_TEST_TMPDIR/bin/sh" -c 'echo ok'
      [ "$status" -eq 0 ]
      [ "$output" = ok ]
      ;;
    *) false ;;
  esac
}

@test "command in front of a special built-in keeps the shell alive when it fails (POSIX.1-2024 2.8.1, note 1), except in bash 3.2 POSIX mode and posh" {
  run_lab_c 'command . /nonexistent-lab-file-for-dot 2>/dev/null; echo survived'
  got_status=$status
  got_output=$output
  case $FAMILY in
    bash)
      case $VERSION in
        3.2*)
          if run_lab_c '[ -o posix ]' && [ "$status" -eq 0 ]; then
            [ "$got_status" -ne 0 ]
            [ -z "$got_output" ]
          else
            [ "$got_status" -eq 0 ]
            [ "$got_output" = survived ]
          fi
          ;;
        *)
          [ "$got_status" -eq 0 ]
          [ "$got_output" = survived ]
          ;;
      esac
      ;;
    posh)
      # posh 0.14.1 does not implement the `command` exemption for special built-in errors.
      [ "$got_status" -ne 0 ]
      [ -z "$got_output" ]
      ;;
    zsh | zsh-sh | dash | ksh93 | mksh | yash | busybox)
      [ "$got_status" -eq 0 ]
      [ "$got_output" = survived ]
      ;;
    *) false ;;
  esac
}
