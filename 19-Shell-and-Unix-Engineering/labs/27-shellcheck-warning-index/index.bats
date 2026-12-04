#!/usr/bin/env bats
# Bats lab for the ShellCheck Warning Index.
# Two kinds of test live here.
# The scan tests run the real ShellCheck over a bad and a fixed fixture for every index row (index.tsv,
# fixtures.sh, scan.sh), so every code, family, severity, dialect and optional-check claim in the note is
# measured against the tool.
# The probe tests run the runtime behavior behind selected rows under the shell under test (LAB_SHELL),
# so the matrix proves which shells diverge.
# The index records ShellCheck 0.11.0, the version the gate pins. The first test asserts which ShellCheck is
# installed: 0.11.0, the 0.10.0 that Debian 13 packages (whose three measured differences the scan tests
# assert), or none (the Alpine image); the scan tests skip, with that reason, only where there is none,
# and fail on any other version, whose findings nobody has measured.

setup() {
  load ../lib/lab
  export TMPDIR="$BATS_TEST_TMPDIR"
  SCAN="$BATS_TEST_DIRNAME/scan.sh"
  FIXTURES="$BATS_TEST_DIRNAME/fixtures.sh"
  PROBE="$BATS_TEST_DIRNAME/probe.sh"
  INDEX="$BATS_TEST_DIRNAME/index.tsv"
  if command -v shellcheck >/dev/null 2>&1; then
    SC_VERSION=$(shellcheck --version) || return 1
    SC_VERSION=${SC_VERSION#*version: }
    SC_VERSION=${SC_VERSION%%$'\n'*}
  else
    SC_VERSION=none
  fi
}

# need_shellcheck: skip the calling scan test where no ShellCheck is installed; fail on an unmeasured version.
need_shellcheck() {
  case $SC_VERSION in
    0.11.0 | 0.10.0) ;;
    none) skip "ShellCheck is not installed here (test 1 asserts its absence)" ;;
    *)
      echo "ShellCheck $SC_VERSION is neither the pinned 0.11.0 nor the measured 0.10.0" >&3
      return 1
      ;;
  esac
}

# kv KEY: set KV to the value of the first KEY=value line of the output; fail if there is none.
kv() {
  local line
  KV=
  for line in "${lines[@]}"; do
    case $line in
      "$1="*)
        KV=${line#*=}
        return 0
        ;;
      *) ;;
    esac
  done
  return 1
}

# expect KEY VALUE: fail unless the output has KEY=VALUE.
expect() {
  kv "$1" && [ "$KV" = "$2" ]
}

# expect_positive KEY: fail unless the output has KEY=N with N greater than zero.
expect_positive() {
  kv "$1" && [ "$KV" -gt 0 ]
}

# check_family FAMILY COUNT: scan every index row of FAMILY and require exactly COUNT rows.
# Each row must draw its code in the bad fixture, not in the fixed one, at the severity the index records.
check_family() {
  local want=$1 rows=0 code family severity
  while IFS=$'\t' read -r code family _ severity; do
    [ "$family" = "$want" ] || continue
    run_lab "$SCAN" row "$code"
    [ "$status" -eq 0 ] || {
      echo "$code: scan failed: $output" >&3
      return 1
    }
    expect code "$code" || return 1
    if [ "$SC_VERSION" = 0.10.0 ] && [ "$code" = SC2329 ]; then
      # SC2329 is new in 0.11.0: 0.10.0 reports the never-called function as SC2317 instead.
      expect bad 0 && expect fix 0 && expect severity none || return 1
      run_lab "$SCAN" other "$code" SC2317
      [ "$status" -eq 0 ] && expect_positive bad || return 1
      rows=$((rows + 1))
      continue
    fi
    expect_positive bad || {
      echo "$code: the bad fixture drew no $code" >&3
      return 1
    }
    expect fix 0 || {
      echo "$code: the fixed fixture still draws $code" >&3
      return 1
    }
    expect severity "$severity" || {
      echo "$code: severity is $KV, the index says $severity" >&3
      return 1
    }
    rows=$((rows + 1))
  done <"$INDEX"
  [ "$rows" -eq "$2" ] || {
    echo "$want: $rows rows, expected $2" >&3
    return 1
  }
}

@test "the installed ShellCheck is the pinned 0.11.0, Debian's packaged 0.10.0, or absent" {
  run_lab "$SCAN" version
  case $SC_VERSION in
    0.11.0 | 0.10.0)
      [ "$status" -eq 0 ]
      [[ $output == *"version: $SC_VERSION"* ]]
      ;;
    none) [ "$status" -eq 127 ] ;;
    *)
      echo "ShellCheck $SC_VERSION is neither the pinned 0.11.0 nor the measured 0.10.0" >&3
      false
      ;;
  esac
}

@test "the index has 83 rows, each a distinct code with a known family" {
  run awk -F'\t' '{ n++; if (seen[$1]++) dup++ } END { print n, dup + 0 }' "$INDEX"
  [ "$output" = "83 0" ]
}

@test "quoting and expansion rows (SC2086 SC2046 SC2068 SC2145 SC2035 SC2045 SC2012 SC2013 ...) draw their code only in the bad fixture" {
  need_shellcheck
  check_family quoting 21
}

@test "exit status and control rows (SC2155 SC2181 SC2164 SC2015 SC2005 SC2024 SC2094 ...) draw their code only in the bad fixture" {
  need_shellcheck
  check_family status 10
}

@test "dataflow rows (SC2034 SC2154 SC2128 SC2030 SC2031 SC2119 SC2120 ...) draw their code only in the bad fixture" {
  need_shellcheck
  check_family dataflow 9
}

@test "evaluation time rows (SC2064 SC2016 SC2029 SC2115 SC2059) draw their code only in the bad fixture" {
  need_shellcheck
  check_family evaltime 5
}

@test "reachability rows (SC2317 SC2329) draw their code only in the bad fixture" {
  need_shellcheck
  check_family reach 2
}

@test "parser, source following and shebang rows (SC1090 SC1091 SC1017 SC1007 SC1035 SC2148 SC2283 SC2113) draw their code only in the bad fixture" {
  need_shellcheck
  check_family parser 8
}

@test "dialect rows (SC3003 to SC3060) draw their code only in the bad fixture" {
  need_shellcheck
  check_family dialect 16
}

@test "legacy style rows (SC2006 SC2162 SC2009) draw their code only in the bad fixture" {
  need_shellcheck
  check_family style 3
}

@test "optional rows (SC2002 SC2248 SC2249 SC2250 SC2292 SC2230 SC2310 SC2311 SC2312) draw their code only with their -o check on" {
  need_shellcheck
  check_family optional 9
  local code family
  while IFS=$'\t' read -r code family _; do
    [ "$family" = optional ] || continue
    run_lab "$SCAN" default "$code"
    [ "$status" -eq 0 ]
    if [ "$SC_VERSION" = 0.10.0 ] && [ "$code" = SC2002 ]; then
      # 0.11.0 made SC2002 optional ("now disabled by default", CHANGELOG); 0.10.0 still reports it by default.
      expect bad 1 || return 1
      continue
    fi
    expect bad 0 || {
      echo "$code: drew a finding with no optional check enabled" >&3
      return 1
    }
  done <"$INDEX"
}

@test "severity is assigned per code, not per family: all four levels occur, and the quoting and status families each span three" {
  run awk -F'\t' '{ n[$4]++; k[$2 SUBSEP $4] = 1 } END { for (s in n) print s, n[s]; for (x in k) { split(x, a, SUBSEP); f[a[1]]++ } for (x in f) print "fam", x, f[x] }' "$INDEX"
  [[ $output == *"error 9"* ]]
  [[ $output == *"warning 43"* ]]
  [[ $output == *"info 24"* ]]
  [[ $output == *"style 7"* ]]
  # The quoting family spans three severities (error, warning, info), and so does the status family (warning, info, style).
  [[ $output == *"fam quoting 3"* ]]
  [[ $output == *"fam status 3"* ]]
}

@test "dialect rows: ShellCheck flags each construct for sh, partly for dash and busybox, and never for ksh or bash" {
  need_shellcheck
  local expected line code dialect a b c d e want
  # code sh dash busybox ksh bash: findings of the code when ShellCheck is told that dialect
  expected='SC3003 1 1 0 0 0
SC3009 1 1 1 0 0
SC3010 1 1 0 0 0
SC3011 1 1 1 0 0
SC3014 1 1 0 0 0
SC3018 1 1 1 0 0
SC3020 1 1 0 0 0
SC3024 1 1 1 0 0
SC3028 1 1 1 0 0
SC3030 1 1 1 0 0
SC3037 1 0 0 0 0
SC3043 1 0 0 0 0
SC3045 1 1 1 0 0
SC3054 1 1 1 0 0
SC3057 1 1 0 0 0
SC3060 1 1 0 0 0'
  while IFS= read -r line; do
    read -r code a b c d e <<<"$line"
    for dialect in sh dash busybox ksh bash; do
      case $dialect in
        sh) want=$a ;;
        dash) want=$b ;;
        busybox) want=$c ;;
        ksh) want=$d ;;
        bash) want=$e ;;
        *) false ;;
      esac
      if [ "$SC_VERSION" = 0.10.0 ] && [ "$code" = SC3003 ] && [ "$dialect" = busybox ]; then
        # 0.10.0 checks busybox like dash here and says "In dash, $'..' is not supported"; 0.11.0 accepts it.
        want=1
      fi
      run_lab "$SCAN" as "$code" "$dialect"
      [ "$status" -eq 0 ]
      expect dialect "$dialect"
      expect bad "$want" || {
        echo "$code under $dialect: expected $want findings, got $KV" >&3
        return 1
      }
    done
  done <<<"$expected"
}

@test "scan.sh and fixtures.sh reject unknown rows and bad usage" {
  run_lab "$SCAN" row SC9999
  [ "$status" -eq 1 ]
  [[ $output == *"no such row"* ]]
  run_lab "$SCAN" nonsense
  [ "$status" -eq 2 ]
  [[ $output == *"usage:"* ]]
  run_lab "$SCAN" as SC3010
  [ "$status" -eq 2 ]
  run_lab "$FIXTURES" SC9999 bad
  [ "$status" -eq 2 ]
  [[ $output == *"usage:"* ]]
  run_lab "$FIXTURES" SC2086
  [ "$status" -eq 2 ]
  run_lab "$PROBE" no-such-mode
  [ "$status" -eq 2 ]
  [[ $output == *"usage:"* ]]
  run find "$BATS_TEST_TMPDIR" -mindepth 1
  [ -z "$output" ]
}

@test "SC2030 SC2031: a variable set in a pipeline stage is lost in some shells and kept in others, a redirection never loses it" {
  run_lab "$PROBE" pipeline
  [ "$status" -eq 0 ]
  expect redirect-loop-sum 6
  expect subshell-var 1
  expect cmdsubst-var 1
  case $(lab_shell_family) in
    bash | dash | zsh-sh | busybox)
      # BusyBox ash is an Almquist shell: the SC2031 wiki lists Ash with Dash and default bash as running every stage in a subshell
      expect pipe-var unset
      expect pipe-loop-sum 0
      ;;
    zsh | ksh93)
      expect pipe-var x
      expect pipe-loop-sum 6
      ;;
    mksh | yash | posh)
      # POSIX.1-2024 XCU 2.13 lets an implementation run any pipeline command in the current environment, so
      # either pairing is legal, but the two results must agree with each other.
      kv pipe-var
      pv=$KV
      kv pipe-loop-sum
      case $pv.$KV in
        unset.0 | x.6) ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "SC2059: data used as a printf format is parsed as a format, data passed with %s is not" {
  run_lab "$PROBE" printfmt
  [ "$status" -eq 0 ]
  # x%sy as a format consumes no argument and prints the empty string for %s, so 2 characters instead of 4
  expect conv-bad-length 2
  expect conv-good-length 4
  # a backslash and t in the format becomes one tab, so 3 characters instead of 4
  expect escape-bad-length 3
  expect escape-good-length 4
}

@test "SC2115: an empty variable before a glob roots the pattern at /, and the :? guard stops the command first" {
  run_lab "$PROBE" emptyglob
  [ "$status" -eq 0 ]
  expect empty-var-pattern rooted
  expect rooted-matches some
  expect guard-status nonzero
  expect guard-output '<>'
}

@test "SC2145: a quoted at-sign next to other text splits into one field per parameter, a quoted star is one field" {
  run_lab "$PROBE" embedded
  [ "$status" -eq 0 ]
  expect at-fields 2
  expect at-first 'x a'
  expect star-fields 1
}

@test "SC2012: GNU and BSD ls write a file name that contains a newline as two lines, BusyBox ls as one, a glob keeps it as one name" {
  run_lab "$PROBE" lsnewline
  [ "$status" -eq 0 ]
  ls_help=$(ls --help 2>&1) || : # BSD ls reports usage with a nonzero status.
  if [[ $ls_help == *BusyBox* ]]; then
    # BusyBox ls passes every name through printable_string2 (coreutils/ls.c), so the newline prints as ? even into a pipe
    expect ls-lines 2
  else
    expect ls-lines 3
  fi
  expect glob-names 2
  run find "$BATS_TEST_TMPDIR" -mindepth 1
  [ -z "$output" ]
}

@test "SC2094: a redirection truncates the file before the command reads it, a temporary file and mv does not" {
  run_lab "$PROBE" truncate
  [ "$status" -eq 0 ]
  expect redirect-size 0
  expect temp-size 4
  expect temp-content bbc
}

@test "SC2070: an unquoted empty variable leaves a one-argument test that is true, a quoted one is false" {
  run_lab "$PROBE" testargs
  [ "$status" -eq 0 ]
  expect unquoted-status 0
  expect quoted-status 1
}

@test "SC2024: the calling shell opens a redirection target before the command runs, the command never writes" {
  run_lab "$PROBE" redirect
  [ "$status" -eq 0 ]
  expect target-created yes
  expect target-written no
}

@test "SC3xxx: which constructs POSIX leaves undefined each shell accepts" {
  run_lab "$PROBE" dialect
  [ "$status" -eq 0 ]
  # every construct reports ok or fail, whatever the shell
  local key
  for key in dbracket local echo-n eqeq substr subst herestring plus-assign ansi-c brace random post-increment; do
    kv "$key" || return 1
    case $KV in
      ok | fail) ;;
      *) return 1 ;;
    esac
  done
  case $(lab_shell_family) in
    bash)
      expect dbracket ok
      expect local ok
      expect echo-n ok
      expect eqeq ok
      expect substr ok
      expect subst ok
      expect herestring ok
      expect plus-assign ok
      expect ansi-c ok
      expect brace ok
      expect random ok
      expect post-increment ok
      ;;
    zsh)
      expect dbracket ok
      expect local ok
      expect echo-n ok
      expect eqeq fail
      expect substr ok
      expect subst ok
      expect herestring ok
      expect plus-assign ok
      expect ansi-c ok
      expect brace ok
      expect random ok
      expect post-increment ok
      ;;
    zsh-sh)
      expect dbracket ok
      expect local ok
      expect echo-n ok
      expect eqeq ok
      expect substr ok
      expect subst ok
      expect herestring ok
      expect plus-assign ok
      expect ansi-c ok
      expect brace fail
      expect random ok
      expect post-increment ok
      ;;
    dash)
      # ansi-c is not asserted: dash 0.5.13 accepts $'...' where the matrix's 0.5.12 does not
      # dbracket only when no external [[ is on PATH: Alpine's BusyBox installs a [[ applet as /usr/bin/[[
      if ! type -P '[[' >/dev/null; then
        expect dbracket fail
      fi
      expect local ok
      expect echo-n ok
      expect eqeq fail
      expect substr fail
      expect subst fail
      expect herestring fail
      expect plus-assign fail
      expect brace fail
      expect random fail
      expect post-increment fail
      ;;
    ksh93)
      # ksh93 has no local, in both ksh93u+ 2012 and ksh93u+m 1.0.10: it spells it typeset
      expect dbracket ok
      expect local fail
      expect echo-n ok
      expect eqeq ok
      expect substr ok
      expect subst ok
      expect herestring ok
      expect plus-assign ok
      expect ansi-c ok
      expect brace ok
      expect random ok
      expect post-increment ok
      ;;
    mksh)
      expect dbracket ok
      expect local ok
      expect echo-n ok
      expect eqeq ok
      expect substr ok
      expect subst ok
      expect herestring ok
      expect plus-assign ok
      expect ansi-c ok
      expect brace ok
      expect random ok
      expect post-increment ok
      ;;
    posh)
      expect dbracket fail
      expect local ok
      expect echo-n ok
      expect eqeq fail
      expect substr fail
      expect subst fail
      expect herestring fail
      expect plus-assign fail
      expect ansi-c fail
      expect brace fail
      ;;
    yash)
      # yash's echo prints -n as an operand unless ECHO_STYLE says otherwise, and yash has no ${x:1:1}
      expect dbracket ok
      expect local ok
      expect echo-n fail
      expect eqeq ok
      expect substr fail
      expect subst ok
      expect herestring ok
      expect plus-assign fail
      expect ansi-c ok
      expect brace fail
      ;;
    busybox)
      # BusyBox 1.37.0 ash has [[, ==, ${x:1:1} and ${x/a/b}, but no <<<, +=, or brace expansion
      expect dbracket ok
      expect local ok
      expect echo-n ok
      expect eqeq ok
      expect substr ok
      expect subst ok
      expect herestring fail
      expect plus-assign fail
      expect ansi-c ok
      expect brace fail
      ;;
    *) false ;;
  esac
}
