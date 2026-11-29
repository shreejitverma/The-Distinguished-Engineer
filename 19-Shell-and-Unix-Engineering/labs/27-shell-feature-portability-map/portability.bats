#!/usr/bin/env bats
# Tests for probe.sh: one non-POSIX feature per test, asserted per shell family.
# Every expectation is an exact value for that family; a family without an entry fails the test.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/probe.sh"
}

# probe NAME: run probe.sh for one feature in the shell under test and set $value to what it computed.
probe() {
  run_lab "$PROBE" "$1"
  [ "$status" -eq 0 ]
  [ "${output%%=*}" = "$1" ]
  value=${output#*=}
}

# bash_mode: print yes when the bash under test runs in POSIX mode (started as sh or with --posix), else no.
bash_mode() {
  run_lab "$PROBE" posix_mode
  [ "$status" -eq 0 ]
  printf '%s\n' "${output#*=}"
}

# expect FAMILY=VALUE...: compare $value with the entry for the shell family under test.
expect() {
  local family pair
  family=$(lab_shell_family)
  for pair in "$@"; do
    if [ "${pair%%=*}" = "$family" ]; then
      if [ "$value" != "${pair#*=}" ]; then
        echo "family $family: expected '${pair#*=}', probe printed '$value'" >&2
        return 1
      fi
      return 0
    fi
  done
  echo "no expectation for family $family" >&2
  return 1
}

@test "probe.sh with no argument prints every feature once as name=value, and rejects an unknown name" {
  run_lab "$PROBE"
  [ "$status" -eq 0 ]
  declared=$(grep -c '^feature [a-z_]* <<' "$PROBE")
  [ "$declared" -ge 20 ]
  [ "${#lines[@]}" -eq "$declared" ]
  names=" "
  for line in "${lines[@]}"; do
    [[ $line =~ ^[a-z_]+= ]]
    name=${line%%=*}
    case $names in
      *" $name "*) false ;;
      *) names="$names$name " ;;
    esac
  done
  run_lab "$PROBE" no_such_feature
  [ "$status" -eq 2 ]
}

@test "posix_mode is yes only for a bash that set -o lists as posix on, and no for every other shell" {
  probe posix_mode
  case $(lab_shell_family) in
    bash)
      run_lab_c 'set -o'
      [ "$status" -eq 0 ]
      if [[ $output =~ posix[[:space:]]+on ]]; then
        [ "$value" = yes ]
      else
        [ "$value" = no ]
      fi
      ;;
    *) expect zsh=no zsh-sh=no dash=no busybox=no posh=no mksh=no ksh93=no yash=no ;;
  esac
}

@test "ANSI-C quoting decodes a tab in every shell except posh and dash before 0.5.13" {
  probe ansi_c_quote
  case $(lab_shell_family) in
    dash)
      # dash gained the syntax in 0.5.13 together with pipefail, so a dash that decodes it has both.
      case $value in
        yes)
          probe pipefail_status
          [ "$value" = 1 ]
          ;;
        no) ;;
        *) false ;;
      esac
      ;;
    *) expect bash=yes zsh=yes zsh-sh=yes busybox=yes posh=no mksh=yes ksh93=yes yash=yes ;;
  esac
}

@test "the function keyword is a syntax the shell accepts everywhere except dash and posh" {
  probe function_keyword
  expect bash=yes zsh=yes zsh-sh=yes dash=no busybox=yes posh=no mksh=yes ksh93=yes yash=yes
}

@test "local scopes a variable in every shell except ksh93, where the command is absent" {
  probe local_builtin
  expect bash=scoped zsh=scoped zsh-sh=scoped dash=scoped busybox=scoped posh=scoped mksh=scoped ksh93=absent yash=scoped
}

@test "the double-bracket command exists in bash, zsh, ksh93, mksh, yash and BusyBox, not in dash or posh" {
  probe double_bracket
  case $(lab_shell_family) in
    dash)
      # dash has no [[, but Alpine's BusyBox installs /usr/bin/[[, which dash runs as an external command.
      run_lab_c 'command -v "[[" >/dev/null 2>&1 && echo external || echo none'
      case $output in
        external) [ "$value" = yes ] ;;
        none) [ "$value" = no ] ;;
        *) false ;;
      esac
      ;;
    *) expect bash=yes zsh=yes zsh-sh=yes busybox=yes posh=no mksh=yes ksh93=yes yash=yes ;;
  esac
}

@test "indexed array assignment parses in bash, zsh, ksh93, mksh and yash only" {
  probe indexed_array
  # yash applies # to each element of ${#a[@]}, so it prints each length (1 1); its count is ${a[#]}.
  expect bash=2 zsh=2 zsh-sh=2 dash=no busybox=no posh=no mksh=2 ksh93=2 yash="1 1"
}

@test "associative arrays through typeset -A exist in bash 4 and later, zsh and ksh93 only" {
  probe assoc_array
  case $(lab_shell_family) in
    bash)
      case $(lab_shell_version) in
        3.*) [ "$value" = no ] ;;
        *) [ "$value" = v ] ;;
      esac
      ;;
    *) expect zsh=v zsh-sh=v dash=no busybox=no posh=no mksh=no ksh93=v yash=no ;;
  esac
}

@test "here-strings are read by cat in bash, zsh, ksh93, mksh and yash, and rejected by dash, posh and BusyBox" {
  probe here_string
  expect bash=hi zsh=hi zsh-sh=hi dash=no busybox=no posh=no mksh=hi ksh93=hi yash=hi
}

@test "set -o pipefail makes a failing first stage fail the pipeline, except in posh and old dash" {
  probe pipefail_status
  case $(lab_shell_family) in
    dash)
      # pipefail is in dash 0.5.13 and in Debian's patched 0.5.12; Alpine's and macOS's 0.5.12 lack it.
      case $value in
        1 | no) ;;
        *) false ;;
      esac
      ;;
    *) expect bash=1 zsh=1 zsh-sh=1 busybox=1 posh=no mksh=1 ksh93=1 yash=1 ;;
  esac
}

@test "set -o lists pipefail exactly when the option works, in every shell" {
  probe pipefail_listed
  listed=$value
  probe pipefail_status
  case $listed in
    yes) [ "$value" = 1 ] ;;
    no) [ "$value" = no ] ;;
    *) false ;;
  esac
}

@test "the alias built-in exists everywhere except posh" {
  probe alias_builtin
  expect bash=yes zsh=yes zsh-sh=yes dash=yes busybox=yes posh=no mksh=yes ksh93=yes yash=yes
}

@test "read -d reads a colon-terminated record in every shell that implements the 2024 option (yash from 2.59)" {
  probe read_delimiter
  case $(lab_shell_family) in
    yash)
      # yash added read -d in 2.59 (yash NEWS, 2025-05-13); 2.58.1 and earlier lack it.
      case $(lab_shell_version) in
        2.[0-9].* | 2.[1-4][0-9].* | 2.5[0-8].* | 2.5[0-8]) [ "$value" = no ] ;;
        *) [ "$value" = a ] ;;
      esac
      ;;
    *) expect bash=a zsh=a zsh-sh=a dash=no busybox=a posh=no mksh=a ksh93=a yash=no ;;
  esac
}

@test "the ** operator in arithmetic expansion is accepted by bash, zsh, ksh93 and BusyBox only" {
  probe arith_power
  expect bash=8 zsh=8 zsh-sh=8 dash=no busybox=8 posh=no mksh=no ksh93=8 yash=no
}

@test "a leading zero is octal in bash, dash and most others, and decimal in native zsh, ksh93 and mksh" {
  probe arith_leading_zero
  expect bash=9 zsh=11 zsh-sh=9 dash=9 busybox=9 posh=9 mksh=11 ksh93=11 yash=9
}

@test "the echo built-in interprets a backslash escape in zsh, dash, posh, mksh and yash, and not in bash, ksh93 or BusyBox" {
  probe echo_escape
  case $(lab_shell_family) in
    bash)
      mode=$(bash_mode)
      case $mode in
        no) [ "$value" = literal ] ;;
        yes)
          # Apple's bash 3.2.57 interprets escapes in POSIX mode; bash 5.3 does not (measured on macOS 27.3).
          case $(lab_shell_version) in
            3.*) [ "$value" = literal ] || [ "$value" = interpreted ] ;;
            *) [ "$value" = literal ] ;;
          esac
          ;;
        *) false ;;
      esac
      ;;
    *) expect zsh=interpreted zsh-sh=literal dash=interpreted busybox=literal posh=interpreted mksh=interpreted ksh93=literal yash=interpreted ;;
  esac
}

@test "brace expansion is on in bash, native zsh, ksh93 and mksh, and off in zsh as sh, dash, posh, BusyBox and yash" {
  probe brace_expansion
  expect bash="a b" zsh="a b" zsh-sh="{a,b}" dash="{a,b}" busybox="{a,b}" posh="{a,b}" mksh="a b" ksh93="a b" yash="{a,b}"
}

@test "an unquoted parameter is field split in every shell except native zsh" {
  probe unquoted_split
  expect bash=2 zsh=1 zsh-sh=2 dash=2 busybox=2 posh=2 mksh=2 ksh93=2 yash=2
}

@test "dollar-10 is parameter one followed by a zero everywhere except native zsh" {
  probe positional_ten
  expect bash=a0 zsh=j zsh-sh=a0 dash=a0 busybox=a0 posh=a0 mksh=a0 ksh93=a0 yash=a0
}

@test "trap accepts the ERR pseudo-signal in bash, zsh, ksh93, mksh and BusyBox only" {
  probe err_trap
  expect bash=yes zsh=yes zsh-sh=yes dash=no busybox=yes posh=no mksh=yes ksh93=yes yash=no
}

@test "the double-parenthesis arithmetic command evaluates in bash, zsh, ksh93 and mksh only" {
  probe arith_command
  expect bash=yes zsh=yes zsh-sh=yes dash=no busybox=no posh=no mksh=yes ksh93=yes yash=no
}

@test "process substitution passes two names to cat in bash, zsh, ksh93 and BusyBox; yash reads only the last" {
  probe process_subst
  case $(lab_shell_family) in
    bash)
      mode=$(bash_mode)
      case $mode in
        no) [ "$value" = "a b" ] ;;
        yes)
          # bash 5.1 made process substitution available in POSIX mode (bash-5.3 NEWS, bash-5.1 section, item u).
          case $(lab_shell_version) in
            3.* | 4.*) [ "$value" = no ] ;;
            *) [ "$value" = "a b" ] ;;
          esac
          ;;
        *) false ;;
      esac
      ;;
    *) expect zsh="a b" zsh-sh="a b" dash=no busybox="a b" posh=no mksh=no ksh93="a b" yash=b ;;
  esac
}

@test "the at-Q parameter transformation round-trips in bash 4.4 and later and in mksh only" {
  probe transform_quote
  case $(lab_shell_family) in
    bash)
      case $(lab_shell_version) in
        3.* | 4.[0-3].*) [ "$value" = no ] ;;
        *) [ "$value" = roundtrip ] ;;
      esac
      ;;
    *) expect zsh=no zsh-sh=no dash=no busybox=no posh=no mksh=roundtrip ksh93=no yash=no ;;
  esac
}

@test "substitution in a parameter expansion replaces every match everywhere except dash and posh" {
  probe pattern_substitution
  expect bash=bXb zsh=bXb zsh-sh=bXb dash=no busybox=bXb posh=no mksh=bXb ksh93=bXb yash=bXb
}
