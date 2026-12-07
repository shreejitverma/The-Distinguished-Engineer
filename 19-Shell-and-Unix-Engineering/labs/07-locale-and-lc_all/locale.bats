#!/usr/bin/env bats
# Tests for the locale lab: the precedence of LC_ALL, LC_xxx and LANG, what setlocale(3) does
# with a name it cannot load, how a shell reacts to a locale at startup and on assignment to
# LC_ALL, and how the same variables change grep and sort.
# Only the locales C and C.UTF-8 are assumed to exist.
# Anything that needs a further locale (en_US.UTF-8, de_DE.UTF-8) is detected from the C library first.

setup_file() {
  # Compile the probe once for the whole file; a missing compiler must fail loudly here.
  "${CC:-cc}" -Wall -Wextra -Werror -o "$BATS_FILE_TMPDIR/locale_probe" \
    "$BATS_TEST_DIRNAME/locale_probe.c"
}

setup() {
  load ../lib/lab
  PROBE="$BATS_FILE_TMPDIR/locale_probe"
  RESOLVE="$BATS_TEST_DIRNAME/resolve-locale.sh"
  SHELLPROBE="$BATS_TEST_DIRNAME/shell-probe.sh"
}

# clean_env VAR=VALUE... -- CMD...: run CMD with only PATH and the given assignments set, so
# an inherited LANG or LC_* from the host never leaks in.
clean_env() {
  local assigns=()
  while [ "$1" != "--" ]; do
    assigns+=("$1")
    shift
  done
  shift
  env -i PATH="$PATH" "${assigns[@]}" "$@"
}

# probe_value KEY [VAR=VALUE...]: print one key of the C probe's output under a clean environment.
probe_value() {
  local key=$1 out
  shift
  out=$(clean_env "$@" -- "$PROBE") || return
  printf '%s\n' "$out" | awk -F= -v k="$key" '$1 == k { print $2 }'
}

# resolve ALL CTYPE LANG: run the resolver under the shell under test for LC_CTYPE.
# An empty value means unset for locale purposes, so every variable the resolver reads is
# given explicitly and nothing leaks in from the host.
resolve() {
  LC_ALL=$1 LC_CTYPE=$2 LC_COLLATE='' LANG=$3 run_lab "$RESOLVE" LC_CTYPE
}

# bogus_name_accepted: succeed when the C library accepts a locale name that cannot exist
# (musl does; glibc and macOS return NULL from setlocale).
bogus_name_accepted() {
  local result
  result=$(probe_value setlocale LC_ALL=zz_ZZ.UTF-8) || return
  [ "$result" = ok ]
}

@test "XBD 8.2: LC_ALL beats LC_CTYPE, which beats LANG, and the C library agrees" {
  # check ALL CTYPE LANG WANT MB1: the resolver and the C library must both report WANT for
  # LC_CTYPE, and MB_CUR_MAX is 1 exactly when MB1 is yes.
  check() {
    local mbmax probe_result
    resolve "$1" "$2" "$3"
    [ "$status" -eq 0 ]
    [ "$output" = "$4" ]
    probe_result=$(probe_value ctype LC_ALL="$1" LC_CTYPE="$2" LANG="$3")
    [ "$probe_result" = "$4" ]
    mbmax=$(probe_value mb_cur_max LC_ALL="$1" LC_CTYPE="$2" LANG="$3")
    if [ "$5" = yes ]; then
      [ "$mbmax" = 1 ]
    else
      [ "$mbmax" -gt 1 ]
    fi
  }
  check C C.UTF-8 C.UTF-8 C yes
  check '' C.UTF-8 C C.UTF-8 no
  check '' C C.UTF-8 C yes
  check '' '' C.UTF-8 C.UTF-8 no
  check C.UTF-8 C C C.UTF-8 no
}

@test "XBD 8.2: an empty LC_ALL is ignored, so LC_CTYPE takes effect" {
  resolve '' C.UTF-8 C
  [ "$output" = C.UTF-8 ]
  probe_result=$(probe_value ctype LC_ALL= LC_CTYPE=C.UTF-8 LANG=C)
  [ "$probe_result" = C.UTF-8 ]
  probe_result=$(probe_value mb_cur_max LC_ALL= LC_CTYPE=C.UTF-8 LANG=C)
  [ "$probe_result" -gt 1 ]
}

@test "with every variable unset the resolver says default and the C library picks C or C.UTF-8" {
  resolve '' '' ''
  [ "$output" = default ]
  ctype=$(probe_value ctype)
  mbmax=$(probe_value mb_cur_max)
  if bogus_name_accepted; then
    # musl: the default locale is C.UTF-8
    [ "$ctype" = C.UTF-8 ]
    [ "$mbmax" -gt 1 ]
  else
    # glibc and macOS: the default locale is the C locale
    [ "$ctype" = C ]
    [ "$mbmax" = 1 ]
  fi
}

@test "an unknown locale name makes setlocale fail and leaves the program in C, except on musl" {
  setloc=$(probe_value setlocale LC_ALL=zz_ZZ.UTF-8)
  ctype=$(probe_value ctype LC_ALL=zz_ZZ.UTF-8)
  mbmax=$(probe_value mb_cur_max LC_ALL=zz_ZZ.UTF-8)
  case $setloc in
    NULL)
      # POSIX setlocale: the global locale is not changed on failure
      [ "$ctype" = C ]
      [ "$mbmax" = 1 ]
      ;;
    ok)
      # musl keeps the name and processes every non-C locale as UTF-8
      [ "$ctype" = zz_ZZ.UTF-8 ]
      [ "$mbmax" -gt 1 ]
      ;;
    *) false ;;
  esac
}

@test "one bad category makes setlocale(LC_ALL, \"\") fail as a whole" {
  # LC_CTYPE is a valid UTF-8 locale and LC_COLLATE is not loadable: POSIX requires all error
  # checking before any change, so the valid category must not be applied either (glibc, macOS).
  # musl accepts the bad name instead.
  setloc=$(probe_value setlocale LC_CTYPE=C.UTF-8 LC_COLLATE=zz_ZZ.UTF-8)
  mbmax=$(probe_value mb_cur_max LC_CTYPE=C.UTF-8 LC_COLLATE=zz_ZZ.UTF-8)
  case $setloc in
    NULL) [ "$mbmax" = 1 ] ;;
    ok)
      bogus_name_accepted
      [ "$mbmax" -gt 1 ]
      ;;
    *) false ;;
  esac
}

@test "C and C.UTF-8 differ in what a character is, and neither changes collation" {
  probe_result=$(probe_value mb_cur_max LC_ALL=C)
  [ "$probe_result" = 1 ]
  probe_result=$(probe_value mb_cur_max LC_ALL=C.UTF-8)
  [ "$probe_result" -gt 1 ]
  probe_result=$(probe_value mbrtowc_e_acute LC_ALL=C.UTF-8)
  [ "$probe_result" = 2 ]
  # In the C locale the two bytes are never one character: a single byte (macOS, musl) or EILSEQ (glibc).
  probe_result=$(probe_value mbrtowc_e_acute LC_ALL=C)
  case $probe_result in
    1 | EILSEQ) true ;;
    *) false ;;
  esac
  # strcoll("a", "B") is positive in both: 'a' (0x61) sorts after 'B' (0x42) by code point.
  probe_result=$(probe_value strcoll_a_B LC_ALL=C)
  [ "$probe_result" = 1 ]
  probe_result=$(probe_value strcoll_a_B LC_ALL=C.UTF-8)
  [ "$probe_result" = 1 ]
}

@test "the radix character follows LC_NUMERIC only where the library implements it" {
  radix=$(probe_value radix LC_ALL=de_DE.UTF-8)
  setloc=$(probe_value setlocale LC_ALL=de_DE.UTF-8)
  if bogus_name_accepted; then
    # musl: localeconv() is a constant table with a period
    [ "$radix" = . ]
  else
    case $setloc in
      ok) [ "$radix" = , ] ;;
      NULL) [ "$radix" = . ] ;;
      *) false ;;
    esac
  fi
}

@test "LC_ALL decides what grep calls one character" {
  # The line is U+00E9 as the two UTF-8 bytes C3 A9. '^.$' matches only if grep sees one character.
  count() {
    local rc=0
    printf '\303\251\n' | clean_env "$@" -- grep -c '^.$' || rc=$?
    case $rc in
      0 | 1) return 0 ;;
      *) return "$rc" ;;
    esac
  }
  match_count=$(count LC_ALL=C.UTF-8)
  [ "$match_count" = 1 ]
  match_count=$(count LC_ALL=C)
  [ "$match_count" = 0 ]
  # LC_ALL overrides LC_CTYPE in both directions.
  match_count=$(count LC_ALL=C LC_CTYPE=C.UTF-8)
  [ "$match_count" = 0 ]
  match_count=$(count LC_ALL=C.UTF-8 LC_CTYPE=C)
  [ "$match_count" = 1 ]
  # An empty LC_ALL does not override anything.
  match_count=$(count LC_ALL= LC_CTYPE=C.UTF-8)
  [ "$match_count" = 1 ]
}

@test "sort uses LC_COLLATE through LC_ALL, and byte order where the locale is not installed" {
  input='B\na\nb\nA\n'
  order() {
    local sorted
    sorted=$(printf '%b' "$input" | clean_env "$@" -- sort) || return
    printf '%s\n' "$sorted" | tr '\n' ' '
  }
  c_order=$(order LC_ALL=C)
  [ "$c_order" = "A B a b " ]
  # C.UTF-8 collates by code point everywhere, so it matches the C locale.
  sorted_order=$(order LC_ALL=C.UTF-8)
  [ "$sorted_order" = "$c_order" ]
  coll=$(probe_value strcoll_a_B LC_ALL=en_US.UTF-8)
  case $coll in
    -1)
      # en_US.UTF-8 is installed and collates 'a' before 'B': dictionary order
      en_order=$(order LC_ALL=en_US.UTF-8)
      case $en_order in
        "a A b B ") true ;;
        *) false ;;
      esac
      # LC_COLLATE alone takes effect, and LC_ALL=C overrides it
      sorted_order=$(order LC_COLLATE=en_US.UTF-8)
      [ "$sorted_order" = "$en_order" ]
      sorted_order=$(order LC_ALL=C LC_COLLATE=en_US.UTF-8)
      [ "$sorted_order" = "$c_order" ]
      ;;
    1)
      # not installed (setlocale failed, program stayed in C) or musl (strcoll is strcmp)
      sorted_order=$(order LC_ALL=en_US.UTF-8)
      [ "$sorted_order" = "$c_order" ]
      ;;
    *) false ;;
  esac
}

@test "a shell sees U+00E9 as one character or two bytes at startup and after LC_ALL is assigned" {
  # Columns: start, after LC_ALL=C, after LC_ALL=C.UTF-8, with the shell started in C.UTF-8.
  LC_ALL=C.UTF-8 run_lab "$SHELLPROBE"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  got="${lines[0]} | ${lines[1]} | ${lines[2]}"
  aware="start len=1 q=match | assigned-C len=2 q=nomatch | assigned-UTF-8 len=1 q=match"
  bytes="start len=2 q=nomatch | assigned-C len=2 q=nomatch | assigned-UTF-8 len=2 q=nomatch"
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | ksh93) [ "$got" = "$aware" ] ;;
    yash)
      # yash 2.58.1 (measured on Alpine): one character at every stage; the assignment
      # LC_ALL=C inside the script does not change how it counts or matches s.
      [ "$got" = "start len=1 q=match | assigned-C len=1 q=match | assigned-UTF-8 len=1 q=match" ]
      ;;
    busybox)
      # Alpine's BusyBox 1.37.0 is fully aware; Debian's 1.37.0 build counts characters in
      # ${#s} but its ? pattern never matches the two-byte character.
      case $got in
        "$aware" | "start len=1 q=nomatch | assigned-C len=2 q=nomatch | assigned-UTF-8 len=1 q=nomatch") true ;;
        *) false ;;
      esac
      ;;
    mksh)
      # Alpine's mksh R59 2020/10/31 is bytewise until set -U; Debian's R59 2025/04/26 build
      # follows the locale at startup and on assignment.
      case $(lab_shell_version) in
        *2020/*) [ "$got" = "$bytes" ] ;;
        *) [ "$got" = "$aware" ] ;;
      esac
      ;;
    posh) [ "$got" = "$bytes" ] ;;
    dash)
      # dash 0.5.12 (measured on Debian) and older never call setlocale, so every stage is
      # bytewise; dash 0.5.13.5 calls it in changelocale() and is not measured here, so a
      # newer dash makes this arm fail on purpose until its row is measured.
      [ "$got" = "$bytes" ]
      ;;
    *) false ;;
  esac
}

@test "the single-character pattern matches exactly when the shell reports one character" {
  # Debian's BusyBox 1.37.0 build is the measured exception: len=1 with q=nomatch.
  family=$(lab_shell_family)
  for l in C C.UTF-8; do
    LC_ALL=$l run_lab "$SHELLPROBE"
    [ "$status" -eq 0 ]
    [ "${#lines[@]}" -eq 3 ]
    for line in "${lines[@]}"; do
      case $line in
        *"len=1 q=match" | *"len=2 q=nomatch") true ;;
        *"len=1 q=nomatch") [ "$family" = busybox ] ;;
        *) false ;;
      esac
    done
  done
}

@test "a shell assignment to LC_ALL that is not exported never reaches a child" {
  # LANG=C.UTF-8 is exported and LC_ALL is unset; assigning LC_ALL=C without export must not
  # change what the child grep sees, and export must.
  # shellcheck disable=SC2016 # the code belongs to the shell under test
  run_lab_c 'unset LC_ALL LC_CTYPE; LANG=C.UTF-8; export LANG; LC_ALL=C; printf "\303\251\n" | grep -c "^.\$"'
  [ "$status" -eq 0 ]
  [ "$output" = 1 ]
  # grep -c prints 0 and exits 1 when no line matches.
  # shellcheck disable=SC2016 # the code belongs to the shell under test
  run_lab_c 'unset LC_ALL LC_CTYPE; LANG=C.UTF-8; export LANG; LC_ALL=C; export LC_ALL; printf "\303\251\n" | grep -c "^.\$"'
  [ "$status" -eq 1 ]
  [ "$output" = 0 ]
}
