#!/usr/bin/env bats
# Tests for the "LC_ALL=C for Speed" note: what LC_ALL=C changes, which variable wins, and what it breaks.
# Timing is never asserted except as a lower bound on a one-second sleep; the note's speed numbers
# come from bench.sh, run by hand once.

setup_file() {
  "${CC:-cc}" -O2 -Wall -Wextra -Werror -o "$BATS_FILE_TMPDIR/walltime" "$BATS_TEST_DIRNAME/walltime.c"
  "${CC:-cc}" -O2 -Wall -Wextra -Werror -o "$BATS_FILE_TMPDIR/localeprobe" "$BATS_TEST_DIRNAME/localeprobe.c"
}

setup() {
  load ../lib/lab
  WALLTIME="$BATS_FILE_TMPDIR/walltime"
  PROBE="$BATS_FILE_TMPDIR/localeprobe"
  DEMO="$BATS_TEST_DIRNAME/lcdemo.sh"
  BENCH="$BATS_TEST_DIRNAME/bench.sh"
}

# e_acute: the two bytes of U+00E9 in UTF-8, built at run time so this file stays ASCII.
e_acute() { printf '\303\251'; }

@test "LC_ALL=C sorts by byte value even when LANG and LC_COLLATE ask for another locale" {
  local err="$BATS_TEST_TMPDIR/shell.err" fam got_err
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '{ printf "b\nA\na\nB\n_x\n-y\n\303\251\ne\nf\nZ\n" | LANG=en_US.UTF-8 LC_COLLATE=en_US.UTF-8 LC_ALL=C sort; } 2>"$1"' _ "$err"
  [ "$status" -eq 0 ]
  expected=$(printf -- '-y\nA\nB\nZ\n_x\na\nb\ne\nf\n\303\251')
  [ "$output" = "$expected" ]
  # ksh93 and Debian's mksh also pass prefix locale assignments through setlocale in the shell,
  # so they warn on stderr when the C library lacks en_US.UTF-8; sort's output is unchanged.
  fam=$(lab_shell_family)
  got_err=$(<"$err")
  if ! LC_ALL=en_US.UTF-8 "$PROBE" >/dev/null 2>&1; then
    case $fam in
      ksh93) [ "$got_err" = $'en_US.UTF-8: unknown locale\nen_US.UTF-8: unknown locale' ] ;;
      mksh)
        case $got_err in
          "" | *"setlocale: No such file or directory") ;;
          *) false ;;
        esac
        ;;
      *) [ -z "$got_err" ] ;;
    esac
  else
    [ -z "$got_err" ]
  fi
}

@test "LC_ALL beats LC_COLLATE and LANG: collation is C and strcoll agrees with strcmp" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'LC_ALL=C LC_COLLATE=C.UTF-8 LANG=C.UTF-8 "$1"' _ "$PROBE"
  [ "$status" -eq 0 ]
  [ "$output" = "LC_COLLATE=C LC_CTYPE=C MB_CUR_MAX=1 strcoll_a_B=1 strcmp_a_B=1" ]
}

@test "without LC_ALL a per-category variable beats LANG, and LANG fills the other categories" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'unset LC_ALL; LC_COLLATE=C LANG=C.UTF-8 "$1"' _ "$PROBE"
  [ "$status" -eq 0 ]
  case $output in
    "LC_COLLATE=C LC_CTYPE=C.UTF-8 MB_CUR_MAX="*" strcoll_a_B=1 strcmp_a_B=1") ;;
    *) false ;;
  esac
  mb=${output#*MB_CUR_MAX=}
  mb=${mb%% *}
  [ "$mb" -gt 1 ]
}

@test "an empty LC_ALL is ignored (POSIX.1-2024 XBD 8.2: defined and not null)" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'LC_ALL= LC_COLLATE=C LANG=C.UTF-8 "$1"' _ "$PROBE"
  [ "$status" -eq 0 ]
  case $output in
    "LC_COLLATE=C LC_CTYPE=C.UTF-8 "*) ;;
    *) false ;;
  esac
}

@test "UTF-8 byte order is code point order, so C and C.UTF-8 sort the same text identically" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '
    d=$1
    printf "z\n\360\237\230\200\n\342\202\254\n\303\251\nA\n_\na\n" >"$d/in"
    LC_ALL=C sort "$d/in" >"$d/c"
    LC_ALL=C.UTF-8 sort "$d/in" >"$d/u"
    cmp "$d/c" "$d/u" && od -An -tx1 "$d/c" | tr -s " \n" " "
  ' _ "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  # A _ a z, then U+00E9 (c3 a9), U+20AC (e2 82 ac), U+1F600 (f0 9f 98 80).
  [ "$output" = " 41 0a 5f 0a 61 0a 7a 0a c3 a9 0a e2 82 ac 0a f0 9f 98 80 0a " ]
}

@test "a case-folding sort order fed to a byte-comparing comm silently loses common lines" {
  run_lab "$DEMO" comm-mismatch "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = "f1=a B c D common=0" ]
}

@test "the same data sorted and compared in one collation loses nothing" {
  run_lab "$DEMO" comm-consistent "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = "f1=B D a c common=2" ]
}

@test "a prefix assignment reaches one child only and an unexported assignment reaches none" {
  run_lab "$DEMO" scope
  [ "$status" -eq 0 ]
  [ "$output" = "during=C after=none unexported=none exported=C" ]
}

@test "an unknown lcdemo mode is rejected" {
  run_lab "$DEMO" no-such-mode
  [ "$status" -eq 2 ]
}

@test "under LC_ALL=C pathname expansion orders by byte and a bracket range is the ASCII range" {
  mkdir "$BATS_TEST_TMPDIR/g"
  : >"$BATS_TEST_TMPDIR/g/a"
  : >"$BATS_TEST_TMPDIR/g/B"
  : >"$BATS_TEST_TMPDIR/g/c"
  : >"$BATS_TEST_TMPDIR/g/D"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'cd "$1" && LC_ALL=C && export LC_ALL && echo * && case B in [a-z]) echo lower ;; *) echo not-lower ;; esac' _ "$BATS_TEST_TMPDIR/g"
  [ "$status" -eq 0 ]
  [ "$output" = "B D a c
not-lower" ]
}

@test "under LC_ALL=C every shell counts the two bytes of a UTF-8 character as two" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  LC_ALL=C run_lab_c 'x=$(printf "\303\251"); echo "${#x}"'
  [ "$status" -eq 0 ]
  [ "$output" = 2 ]
}

@test "under LC_ALL=C.UTF-8 the character count of a UTF-8 string depends on the shell" {
  local fam lineage ver
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  LC_ALL=C.UTF-8 run_lab_c 'x=$(printf "\303\251"); echo "${#x}"'
  [ "$status" -eq 0 ]
  fam=$(lab_shell_family)
  case $fam in
    bash | zsh | zsh-sh | busybox) [ "$output" = 1 ] ;;
    dash)
      # dash 0.5.12 and older count bytes with strlen; dash 0.5.13 added multibyte character counting.
      lineage=$(lab_dash_lineage)
      case $lineage in
        upstream-old | debian-patch) [ "$output" = 2 ] ;;
        upstream-new) [ "$output" = 1 ] ;;
        *) false ;;
      esac
      ;;
    mksh)
      # Alpine's mksh R59 2020/10/31 counts bytes (shell matrix); later releases are not recorded yet,
      # so the only tolerated alternative is the character count, never a third value.
      ver=$(lab_shell_version)
      case $ver in
        *"R59 2020/10/31"*) [ "$output" = 2 ] ;;
        *) [ "$output" = 1 ] || [ "$output" = 2 ] ;;
      esac
      ;;
    yash | posh | ksh93) [ "$output" = 1 ] || [ "$output" = 2 ] ;; # not recorded yet: the note makes no claim
    *) false ;;
  esac
}

@test "awk length of a UTF-8 character: bytes under LC_ALL=C, and gawk counts characters under C.UTF-8" {
  count=0
  ea=$(e_acute)
  awk_list=$(lab_awks)
  while IFS= read -r cmd; do
    [ -n "$cmd" ] || continue
    count=$((count + 1))
    read -r -a words <<<"$cmd"
    flavor=$(lab_awk_flavor "${words[@]}")
    # shellcheck disable=SC2016 # the expansion belongs to the shell under test
    run_lab_c 'x=$1; shift; printf "%s\n" "$x" | LC_ALL=C "$@" "{ print length(\$0) }"' _ "$ea" "${words[@]}"
    [ "$status" -eq 0 ]
    case $flavor in
      gawk | mawk | busybox) [ "$output" = 2 ] ;;
      onetrue)
        # 20200816 (the macOS awk) was measured at 2; other releases are not recorded, so 1 or 2 is tolerated.
        ver=$("${words[@]}" --version 2>&1 </dev/null) || ver=
        ver=${ver##* }
        if [ "$ver" = 20200816 ]; then
          [ "$output" = 2 ]
        else
          [ "$output" = 1 ] || [ "$output" = 2 ]
        fi
        ;;
      *) false ;;
    esac
    if [ "$flavor" = gawk ]; then
      # shellcheck disable=SC2016 # the expansion belongs to the shell under test
      run_lab_c 'x=$1; shift; printf "%s\n" "$x" | LC_ALL=C.UTF-8 "$@" "{ print length(\$0) }"' _ "$ea" "${words[@]}"
      [ "$status" -eq 0 ]
      [ "$output" = 1 ]
    fi
  done <<<"$awk_list"
  [ "$count" -ge 1 ]
}

@test "walltime reports at least the one second a foreground sleep takes" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" 1 /dev/null /bin/sleep 1' _ "$WALLTIME"
  [ "$status" -eq 0 ]
  awk -v t="$output" 'BEGIN { exit !(t >= 1.0 && t < 30.0) }'
}

@test "walltime reports a failing command as status 3" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" 1 /dev/null /bin/sh -c "exit 7"' _ "$WALLTIME"
  [ "$status" -eq 3 ]
}

@test "bench.sh prints one line with both timings and the ratio" {
  awk 'BEGIN { for (i = 0; i < 20000; i++) printf "w%05d\n", (i * 7919) % 20000 }' >"$BATS_TEST_TMPDIR/in"
  run_lab "$BENCH" "$WALLTIME" "$BATS_TEST_TMPDIR/in" C.UTF-8 1
  [ "$status" -eq 0 ]
  [[ $output =~ ^sort\ C=[0-9]+\.[0-9]{3}\ C\.UTF-8=[0-9]+\.[0-9]{3}\ ratio=[0-9]+\.[0-9]$ ]]
}
