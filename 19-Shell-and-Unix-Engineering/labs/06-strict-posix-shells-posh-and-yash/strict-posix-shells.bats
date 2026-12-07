#!/usr/bin/env bats
# Strict POSIX shells: what posh removes, what yash POSIXly-correct mode refuses, and where both differ from dash.
# Run under the shell under test with LAB_SHELL (for example LAB_SHELL=posh or LAB_SHELL=yash).
# A "recorded, not asserted" arm marks a shell family this lab has not measured for that behavior.

setup() {
  load ../lib/lab
  BATTERY="$BATS_TEST_DIRNAME/battery.sh"
  OPTIND_PROBE="$BATS_TEST_DIRNAME/optind.sh"
}

# lines TEXT...: print each argument on its own line (the shape of battery.sh output).
lines() {
  printf '%s\n' "$@"
}

@test "baseline: every construct POSIX requires is accepted by the shell under test" {
  run_lab "$BATTERY" baseline
  [ "$status" -eq 0 ]
  local accepted
  accepted=$(grep -c ':yes$' <<<"$output")
  [ "$accepted" -eq 13 ]
  [[ $output != *:no* ]]
}

@test "battery: an unknown mode is a usage error with exit status 2" {
  run_lab "$BATTERY" bogus
  [ "$status" -eq 2 ]
  [[ $output == *"usage: battery.sh baseline|ext|ext-strict"* ]]
}

@test "extensions: posh keeps local and ksh arithmetic but drops arrays, double brackets, substrings, and process substitution" {
  run_lab "$BATTERY" ext
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    posh)
      expected=$(lines arrays:no dbracket:no function-kw:no local:yes substr:no replace:no random:no \
        pow:no incr:yes herestring:no procsub:no ansi-c:no pipefail:no)
      [ "$output" = "$expected" ]
      ;;
    yash)
      expected=$(lines arrays:yes dbracket:yes function-kw:yes local:yes substr:no replace:yes random:yes \
        pow:no incr:yes herestring:yes procsub:no ansi-c:yes pipefail:yes)
      [ "$output" = "$expected" ]
      ;;
    dash)
      # ansi-c and pipefail are left out: dash 0.5.13 and later has both, Debian's 0.5.12-12 has pipefail but not ansi-c.
      actual=$(grep -v -e '^ansi-c:' -e '^pipefail:' <<<"$output")
      expected=$(lines arrays:no dbracket:no function-kw:no local:yes substr:no replace:no random:no \
        pow:no incr:no herestring:no procsub:no)
      [ "$actual" = "$expected" ]
      ;;
    bash | zsh | zsh-sh | ksh93 | mksh)
      printf '%s\n' "$output" | grep -qx 'arrays:yes'
      printf '%s\n' "$output" | grep -qx 'dbracket:yes'
      ;;
    busybox)
      # ash has no arrays; its other results depend on the build configuration (recorded, not asserted).
      printf '%s\n' "$output" | grep -qx 'arrays:no'
      ;;
    *) false ;;
  esac
}

@test "extensions: yash POSIXly-correct mode refuses what the default mode accepts, every other shell is unchanged" {
  run_lab "$BATTERY" ext
  [ "$status" -eq 0 ]
  plain=$output
  run_lab "$BATTERY" ext-strict
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    yash)
      # random stays yes: yash decides at startup whether to create RANDOM, so set -o posixly-correct
      # after startup does not remove it (a shell started as sh or with --posix has no RANDOM).
      expected=$(lines arrays:no dbracket:no function-kw:no local:no substr:no replace:no random:yes \
        pow:no incr:no herestring:no procsub:no ansi-c:yes pipefail:yes)
      [ "$output" = "$expected" ]
      [ "$output" != "$plain" ]
      ;;
    bash | zsh | zsh-sh | ksh93 | mksh | busybox | posh | dash)
      [ "$output" = "$plain" ]
      ;;
    *) false ;;
  esac
}

@test "set -o posixly-correct succeeds in yash and in no other shell" {
  run_lab_c '{ set -o posixly-correct; } 2>/dev/null && echo accepted'
  case $(lab_shell_family) in
    yash)
      [ "$status" -eq 0 ]
      [ "$output" = accepted ]
      ;;
    bash | zsh | zsh-sh | ksh93 | mksh | busybox | posh | dash)
      [ "$output" = "" ]
      ;;
    *) false ;;
  esac
}

@test "echo -n: yash prints it literally (XSI echo), the other shells treat it as an option" {
  run_lab_c 'echo -n x; echo y'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    yash) [ "$output" = "$(printf -- '-n x\ny')" ] ;;
    posh | dash | zsh | zsh-sh | ksh93 | mksh | busybox) [ "$output" = xy ] ;;
    bash)
      # bash built for XSI echo (macOS /bin/sh, bash 3.2 in POSIX mode) prints the option literally.
      run_lab_c 'shopt -q xpg_echo && echo on || echo off'
      xpg=$output
      run_lab_c 'echo -n x; echo y'
      case $xpg in
        on) [ "$output" = "$(printf -- '-n x\ny')" ] ;;
        off) [ "$output" = xy ] ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "command -v: yash names an absolute path for echo and printf, posh and mksh for printf, the rest print the bare name" {
  run_lab_c 'command -v echo'
  echo_out=$output
  run_lab_c 'command -v printf'
  printf_out=$output
  case $(lab_shell_family) in
    yash)
      [[ $echo_out == /*/echo ]]
      [[ $printf_out == /*/printf ]]
      ;;
    posh | mksh)
      # Neither posh 0.14.1 nor mksh R59 has a printf builtin, so printf is the PATH binary.
      [ "$echo_out" = echo ]
      [[ $printf_out == /*/printf ]]
      ;;
    dash | bash | zsh | zsh-sh | ksh93 | busybox)
      [ "$echo_out" = echo ]
      [ "$printf_out" = printf ]
      ;;
    *) false ;;
  esac
}

@test "PATH=/nonexistent: yash loses echo and printf, posh and mksh lose printf, the other shells keep both" {
  run_lab_c '{ PATH=/nonexistent; echo hi; } 2>/dev/null'
  echo_status=$status
  echo_out=$output
  run_lab_c '{ PATH=/nonexistent; printf "%s\n" hi; } 2>/dev/null'
  printf_status=$status
  printf_out=$output
  case $(lab_shell_family) in
    yash)
      [ "$echo_status" -eq 127 ]
      [ "$echo_out" = "" ]
      [ "$printf_status" -eq 127 ]
      [ "$printf_out" = "" ]
      ;;
    posh | mksh)
      [ "$echo_status" -eq 0 ]
      [ "$echo_out" = hi ]
      [ "$printf_status" -eq 127 ]
      [ "$printf_out" = "" ]
      ;;
    dash | bash | zsh | zsh-sh | ksh93 | busybox)
      [ "$echo_status" -eq 0 ]
      [ "$echo_out" = hi ]
      [ "$printf_status" -eq 0 ]
      [ "$printf_out" = hi ]
      ;;
    *) false ;;
  esac
}

@test "yash: command -v echo prints nothing and fails once echo is not on PATH" {
  run_lab_c 'PATH=/nonexistent; command -v echo'
  case $(lab_shell_family) in
    yash)
      [ "$status" -eq 1 ]
      [ "$output" = "" ]
      ;;
    posh | dash | bash | zsh | zsh-sh | ksh93 | mksh | busybox)
      [ "$status" -eq 0 ]
      [ "$output" = echo ]
      ;;
    *) false ;;
  esac
}

@test "export x=\$v with spaces in v: only posh field-splits the value" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'v="a b"; export x=$v; echo "[$x]"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    posh) [ "$output" = "[a]" ] ;;
    yash | dash | bash | zsh | zsh-sh | ksh93 | mksh | busybox) [ "$output" = "[a b]" ] ;;
    *) false ;;
  esac
}

@test "set -u with no positional parameters: posh aborts on \"\$@\", the guarded form works everywhere" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '{ (set -u; echo "$@"; echo ok); } 2>/dev/null'
  case $(lab_shell_family) in
    posh)
      [ "$status" -eq 1 ]
      [ "$output" = "" ]
      ;;
    yash | dash | bash | zsh | zsh-sh | ksh93 | mksh | busybox)
      [ "$status" -eq 0 ]
      [ "$output" = "$(printf '\nok')" ]
      ;;
    *) false ;;
  esac
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '(set -u; echo ${1+"$@"}; echo ok)'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '\nok')" ]
}

@test "arithmetic: a leading zero is octal in POSIX shells, so 08 is an error except where the shell is lenient" {
  # shellcheck disable=SC2016 # expand the variables in the shell under test
  run_lab_c '{ echo "$((08))"; } 2>/dev/null'
  case $(lab_shell_family) in
    posh | dash | bash | zsh-sh)
      [ "$status" -ne 0 ]
      [ "$output" = "" ]
      ;;
    yash | zsh)
      [ "$status" -eq 0 ]
      [ "$output" = 8 ]
      ;;
    ksh93 | mksh | busybox)
      # recorded, not asserted: depends on the release
      [ "$status" -ge 0 ]
      ;;
    *) false ;;
  esac
}

@test "a failed dot of a missing file aborts a non-interactive shell where POSIX 2.8.1 says it must" {
  run_lab_c '{ . ./no-such-file-here; echo after; } 2>/dev/null'
  case $(lab_shell_family) in
    posh | yash | dash | ksh93 | zsh-sh)
      [ "$status" -ne 0 ]
      [ "$output" = "" ]
      ;;
    zsh)
      [ "$output" = after ]
      ;;
    bash)
      after=$output
      run_lab_c '[ -o posix ]'
      if [ "$status" -eq 0 ]; then
        [ "$after" = "" ]
      else
        [ "$after" = after ]
      fi
      ;;
    mksh | busybox)
      # recorded, not asserted: depends on the release
      [ "$status" -ge 0 ]
      ;;
    *) false ;;
  esac
}

@test "getopts: OPTIND is an integer after the loop everywhere, but yash reports 1:2 after a bare option" {
  run_lab "$OPTIND_PROBE"
  [ "$status" -eq 0 ]
  first=${output%%$'\n'*}
  rest=${output#*$'\n'}
  expected=$(lines 'opt=b OPTIND=4' 'final OPTIND=4' 'rest=file')
  [ "$rest" = "$expected" ]
  case $(lab_shell_family) in
    yash) [ "$first" = 'opt=a OPTIND=1:2' ] ;;
    posh | dash | bash | ksh93) [ "$first" = 'opt=a OPTIND=2' ] ;;
    zsh) [ "$first" = 'opt=a OPTIND=1' ] ;;
    zsh-sh | mksh | busybox)
      # recorded, not asserted: OPTIND after a bare option is unspecified by POSIX
      [ -n "$first" ]
      ;;
    *) false ;;
  esac
}
