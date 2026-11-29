#!/usr/bin/env bats
# Tests for emu.sh: what zsh's emulate builtin and start-up emulation really change.
# Only zsh has an emulate builtin; every other family must report that, not skip.

setup() {
  load ../lib/lab
  EMU="$BATS_TEST_DIRNAME/emu.sh"
  lab_shell_words
  export LAB_ZSH="${LAB_SHELL_WORDS[0]}"
  FAMILY=$(lab_shell_family)
  export LAB_DIR="$BATS_TEST_TMPDIR/dir"
  mkdir -p "$LAB_DIR"
}

# say TEXT: a TAP diagnostic line, so one run of the suite also captures the real output.
say() {
  printf '# %s\n' "$1" >&3
}

# assert_absent: the probe ran in a shell without emulate and said so.
assert_absent() {
  [ "$status" -eq 3 ]
  [ "$output" = "no emulate" ]
}

@test "only zsh has an emulate builtin" {
  run_lab "$EMU" has-emulate
  [ "$status" -eq 0 ]
  case $FAMILY in
    zsh | zsh-sh) [ "$output" = yes ] ;;
    bash | dash | yash | busybox | posh | mksh | ksh93) [ "$output" = no ] ;;
    *) false ;;
  esac
}

@test "emulate with no argument reports the mode the shell started in" {
  run_lab "$EMU" mode
  [ "$status" -eq 0 ]
  case $FAMILY in
    zsh) [ "$output" = zsh ] ;;
    zsh-sh) [ "$output" = sh ] ;;
    bash | dash | yash | busybox | posh | mksh | ksh93) [ "$output" = none ] ;;
    *) false ;;
  esac
}

@test "emulate sh turns on field splitting of unquoted expansions and zsh turns it off" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  code='x="a b"; set -- $x; echo $#'
  case $FAMILY in
    zsh | zsh-sh)
      run_lab "$EMU" in sh "$code"
      [ "$output" = 2 ]
      run_lab "$EMU" in ksh "$code"
      [ "$output" = 2 ]
      run_lab "$EMU" in zsh "$code"
      [ "$output" = 1 ]
      run_lab "$EMU" in csh "$code"
      [ "$output" = 1 ]
      run_lab "$EMU" in current "$code"
      if [ "$FAMILY" = zsh ]; then [ "$output" = 1 ]; else [ "$output" = 2 ]; fi
      ;;
    bash | dash | yash | busybox | posh | mksh | ksh93)
      run_lab "$EMU" in sh "$code"
      assert_absent
      ;;
    *) false ;;
  esac
}

@test "emulate sh and ksh number arrays from 0 and zsh numbers them from 1" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  code='a=(p q r); echo "${a[1]}|$a"'
  case $FAMILY in
    zsh | zsh-sh)
      run_lab "$EMU" in sh "$code"
      [ "$output" = "q|p" ]
      run_lab "$EMU" in ksh "$code"
      [ "$output" = "q|p" ]
      run_lab "$EMU" in zsh "$code"
      [ "$output" = "p|p q r" ]
      ;;
    bash | dash | yash | busybox | posh | mksh | ksh93)
      run_lab "$EMU" in sh "$code"
      assert_absent
      ;;
    *) false ;;
  esac
}

@test "emulate sh leaves an unmatched glob alone and zsh reports an error" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  code='if { r=$(echo /lab-no-such-dir-*/x); } 2>/dev/null; then echo "literal:$r"; else echo error; fi'
  case $FAMILY in
    zsh | zsh-sh)
      run_lab "$EMU" in sh "$code"
      [ "$output" = "literal:/lab-no-such-dir-*/x" ]
      run_lab "$EMU" in ksh "$code"
      [ "$output" = "literal:/lab-no-such-dir-*/x" ]
      run_lab "$EMU" in zsh "$code"
      [ "$output" = error ]
      run_lab "$EMU" in csh "$code"
      [ "$output" = error ]
      ;;
    bash | dash | yash | busybox | posh | mksh | ksh93)
      run_lab "$EMU" in sh "$code"
      assert_absent
      ;;
    *) false ;;
  esac
}

@test "equals expansion turns =ls into a path in zsh and stays literal in sh" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  code='case $(echo =ls) in /*/ls) echo path ;; =ls) echo literal ;; *) echo other ;; esac'
  case $FAMILY in
    zsh | zsh-sh)
      run_lab "$EMU" in zsh "$code"
      [ "$output" = path ]
      run_lab "$EMU" in sh "$code"
      [ "$output" = literal ]
      ;;
    bash | dash | yash | busybox | posh | mksh | ksh93)
      run_lab "$EMU" in sh "$code"
      assert_absent
      ;;
    *) false ;;
  esac
}

@test "glob substitution of an unquoted expansion is on in sh and off in zsh" {
  : >"$LAB_DIR/a.txt"
  : >"$LAB_DIR/b.txt"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  code='cd "$LAB_DIR" && x="*.txt" && set -- $x && echo "$# $1"'
  case $FAMILY in
    zsh | zsh-sh)
      run_lab "$EMU" in sh "$code"
      [ "$output" = "2 a.txt" ]
      run_lab "$EMU" in zsh "$code"
      [ "$output" = "1 *.txt" ]
      ;;
    bash | dash | yash | busybox | posh | mksh | ksh93)
      run_lab "$EMU" in sh "$code"
      assert_absent
      ;;
    *) false ;;
  esac
}

@test "inside a function \$0 is the function name in zsh and the script name in sh" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  code='f() { echo "${0##*/}"; }; f'
  case $FAMILY in
    zsh | zsh-sh)
      run_lab "$EMU" in zsh "$code"
      [ "$output" = f ]
      run_lab "$EMU" in sh "$code"
      [ "$output" = emu.sh ]
      run_lab "$EMU" in ksh "$code"
      [ "$output" = emu.sh ]
      ;;
    bash | dash | yash | busybox | posh | mksh | ksh93)
      run_lab "$EMU" in sh "$code"
      assert_absent
      ;;
    *) false ;;
  esac
}

@test "echo interprets backslash escapes in zsh and ksh emulation but not in sh emulation" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  code='s=$(echo "a\tb"); if [ "${#s}" -eq 3 ]; then echo interpreted; else echo literal; fi'
  case $FAMILY in
    zsh | zsh-sh)
      run_lab "$EMU" in zsh "$code"
      [ "$output" = interpreted ]
      run_lab "$EMU" in ksh "$code"
      [ "$output" = interpreted ]
      run_lab "$EMU" in sh "$code"
      [ "$output" = literal ]
      ;;
    bash | dash | yash | busybox | posh | mksh | ksh93)
      run_lab "$EMU" in sh "$code"
      assert_absent
      ;;
    *) false ;;
  esac
}

@test "a leading zero is octal in sh emulation and decimal in native zsh" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  code='m=010; echo $((m + 1))'
  case $FAMILY in
    zsh | zsh-sh)
      run_lab "$EMU" in sh "$code"
      [ "$output" = 9 ]
      run_lab "$EMU" in zsh "$code"
      [ "$output" = 11 ]
      run_lab "$EMU" in ksh "$code"
      [ "$output" = 11 ]
      ;;
    bash | dash | yash | busybox | posh | mksh | ksh93)
      run_lab "$EMU" in sh "$code"
      assert_absent
      ;;
    *) false ;;
  esac
}

@test "the same leading-zero arithmetic across shells, with and without emulation" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'm=010; echo $((m + 1))'
  [ "$status" -eq 0 ]
  case $FAMILY in
    bash | dash | zsh-sh | yash | busybox | posh) [ "$output" = 9 ] ;;
    # mksh reads a leading zero as decimal unless "set -o posix" is on.
    zsh | ksh93 | mksh) [ "$output" = 11 ] ;;
    *) false ;;
  esac
}

@test "emulate -c runs the code in the new mode, restores the old one, and keeps the status" {
  run_lab "$EMU" status
  case $FAMILY in
    zsh)
      [ "$status" -eq 0 ]
      [ "$output" = "1 zsh" ]
      ;;
    zsh-sh)
      [ "$status" -eq 0 ]
      [ "$output" = "1 sh" ]
      ;;
    bash | dash | yash | busybox | posh | mksh | ksh93) assert_absent ;;
    *) false ;;
  esac
}

@test "emulate -L is local to a function and plain emulate leaks into the caller" {
  run_lab "$EMU" frag leak
  case $FAMILY in
    zsh | zsh-sh)
      [ "$status" -eq 0 ]
      say "leak.zsh:"
      while IFS= read -r line; do say "  $line"; done <<<"$output"
      [ "${lines[0]}" = "start: mode=zsh shwordsplit=off" ]
      [ "${lines[1]}" = "after emulate -L sh in a function: mode=zsh shwordsplit=off" ]
      [ "${lines[2]}" = "after emulate sh in a function: mode=sh shwordsplit=on" ]
      [ "${#lines[@]}" -eq 3 ]
      ;;
    bash | dash | yash | busybox | posh | mksh | ksh93) assert_absent ;;
    *) false ;;
  esac
}

@test "plain emulate changes only emulation-relevant options and -R resets them all" {
  run_lab "$EMU" frag partial
  case $FAMILY in
    zsh | zsh-sh)
      [ "$status" -eq 0 ]
      say "partial.zsh:"
      while IFS= read -r line; do say "  $line"; done <<<"$output"
      [ "${lines[0]}" = "start: promptpercent=on shwordsplit=off" ]
      [ "${lines[1]}" = "after emulate sh: promptpercent=on shwordsplit=on" ]
      [ "${lines[2]}" = "after emulate -R sh: promptpercent=off shwordsplit=on" ]
      [ "${#lines[@]}" -eq 3 ]
      ;;
    bash | dash | yash | busybox | posh | mksh | ksh93) assert_absent ;;
    *) false ;;
  esac
}

@test "functions defined inside emulate sh -c keep that emulation when called later" {
  run_lab "$EMU" frag sticky
  case $FAMILY in
    zsh | zsh-sh)
      [ "$status" -eq 0 ]
      say "sticky.zsh:"
      while IFS= read -r line; do say "  $line"; done <<<"$output"
      [ "${lines[0]}" = "fni: cshnullglob=on" ]
      [ "${lines[1]}" = "fno after fni: cshnullglob=on" ]
      [ "${lines[2]}" = "after fno: cshnullglob=off" ]
      [ "${lines[3]}" = "g sees 2 fields" ]
      [ "${lines[4]}" = "after g: mode=zsh" ]
      [ "${lines[5]}" = "h sees 1 fields" ]
      [ "${#lines[@]}" -eq 6 ]
      ;;
    bash | dash | yash | busybox | posh | mksh | ksh93) assert_absent ;;
    *) false ;;
  esac
}

@test "emulate -L in a sourced file is restored only when the source ran in a function" {
  run_lab "$EMU" frag scope "$BATS_TEST_TMPDIR"
  case $FAMILY in
    zsh | zsh-sh)
      [ "$status" -eq 0 ]
      say "scope.zsh:"
      while IFS= read -r line; do say "  $line"; done <<<"$output"
      [ "${lines[0]}" = "inside the function: mode=sh" ]
      [ "${lines[1]}" = "after the function: mode=zsh" ]
      [ "${lines[2]}" = "after a top-level source: mode=sh" ]
      [ "${#lines[@]}" -eq 3 ]
      ;;
    bash | dash | yash | busybox | posh | mksh | ksh93) assert_absent ;;
    *) false ;;
  esac
}

@test "emulate NAME looks only at the first letter, so bash means sh and dash means zsh" {
  run_lab "$EMU" names
  case $FAMILY in
    zsh | zsh-sh)
      [ "$status" -eq 0 ]
      say "emulate NAME:"
      while IFS= read -r line; do say "  $line"; done <<<"$output"
      [ "${lines[0]}" = "sh:sh" ]
      [ "${lines[1]}" = "bash:sh" ]
      [ "${lines[2]}" = "dash:zsh" ]
      [ "${lines[3]}" = "ksh:ksh" ]
      [ "${lines[4]}" = "ksh93:ksh" ]
      [ "${lines[5]}" = "csh:csh" ]
      [ "${lines[6]}" = "zsh:zsh" ]
      [ "${lines[7]}" = "rsh:sh" ]
      [ "${lines[8]}" = "xyz:zsh" ]
      [ "${#lines[@]}" -eq 9 ]
      ;;
    bash | dash | yash | busybox | posh | mksh | ksh93) assert_absent ;;
    *) false ;;
  esac
}

@test "a zsh binary picks its start-up emulation from the first letter of argv[0]" {
  run_lab "$EMU" argv0
  case $FAMILY in
    zsh | zsh-sh)
      [ "$status" -eq 0 ]
      say "argv[0]:"
      while IFS= read -r line; do say "  $line"; done <<<"$output"
      [ "${lines[0]}" = "sh:sh" ]
      [ "${lines[1]}" = "ksh:ksh" ]
      [ "${lines[2]}" = "bash:sh" ]
      [ "${lines[3]}" = "zsh:zsh" ]
      [ "${lines[4]}" = "dash:zsh" ]
      [ "${lines[5]}" = "csh:csh" ]
      [ "${lines[6]}" = "fish:zsh" ]
      [ "${lines[7]}" = "xyz:zsh" ]
      [ "${#lines[@]}" -eq 8 ]
      ;;
    bash | dash | yash | busybox | posh | mksh | ksh93) assert_absent ;;
    *) false ;;
  esac
}

@test "start-up emulation also resets IFS and un-special-cases path, which the builtin does not" {
  run_lab "$EMU" startup
  case $FAMILY in
    zsh | zsh-sh)
      [ "$status" -eq 0 ]
      say "start-up versus in-shell:"
      while IFS= read -r line; do say "  $line"; done <<<"$output"
      [ "${lines[0]}" = "native: zsh ifs=4 path=special split=1" ]
      [ "${lines[1]}" = "start-up sh: sh ifs=3 path=plain split=2" ]
      [ "${lines[2]}" = "start-up sh then +o shwordsplit: sh ifs=3 path=plain split=1" ]
      [ "${lines[3]}" = "in-shell sh: sh ifs=4 path=special split=2" ]
      [ "${#lines[@]}" -eq 4 ]
      ;;
    bash | dash | yash | busybox | posh | mksh | ksh93) assert_absent ;;
    *) false ;;
  esac
}

@test "emulate -l lists fewer options than emulate -lR, which resets them all" {
  run_lab "$EMU" lists
  case $FAMILY in
    zsh | zsh-sh)
      [ "$status" -eq 0 ]
      read -r partial full <<<"$output"
      say "emulate -l sh lists $partial options, emulate -lR sh lists $full"
      [ "$partial" -gt 50 ]
      [ "$full" -gt "$partial" ]
      ;;
    bash | dash | yash | busybox | posh | mksh | ksh93) assert_absent ;;
    *) false ;;
  esac
}

@test "emulate -L cannot be combined with -c" {
  case $FAMILY in
    zsh | zsh-sh)
      run_lab_c 'emulate -L sh -c true'
      [ "$status" -eq 1 ]
      [[ $output == *"option -L incompatible with -c"* ]]
      ;;
    bash | dash | yash | busybox | posh | mksh | ksh93)
      run_lab_c 'emulate -L sh -c true'
      [ "$status" -eq 127 ]
      ;;
    *) false ;;
  esac
}

@test "an unquoted expansion is field split in every shell except native zsh" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'x="a b"; set -- $x; echo $#'
  [ "$status" -eq 0 ]
  case $FAMILY in
    zsh) [ "$output" = 1 ] ;;
    bash | dash | yash | busybox | posh | mksh | ksh93 | zsh-sh) [ "$output" = 2 ] ;;
    *) false ;;
  esac
}

@test "an unmatched glob stays literal in every shell except native zsh (POSIX.1-2024 XCU 2.14.3)" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'if { r=$(echo /lab-no-such-dir-*/x); } 2>/dev/null; then echo "literal:$r"; else echo error; fi'
  [ "$status" -eq 0 ]
  case $FAMILY in
    zsh) [ "$output" = error ] ;;
    bash | dash | yash | busybox | posh | mksh | ksh93 | zsh-sh) [ "$output" = "literal:/lab-no-such-dir-*/x" ] ;;
    *) false ;;
  esac
}

@test "\$0 inside a function is unchanged in every shell except native zsh (POSIX.1-2024 XCU 2.9.5)" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'f() { echo "${0##*/}"; }; f' prog
  [ "$status" -eq 0 ]
  case $FAMILY in
    zsh) [ "$output" = f ] ;;
    bash | dash | yash | busybox | posh | mksh | ksh93 | zsh-sh) [ "$output" = prog ] ;;
    *) false ;;
  esac
}
