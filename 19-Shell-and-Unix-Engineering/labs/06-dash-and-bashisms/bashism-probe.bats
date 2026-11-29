#!/usr/bin/env bats
# What dash does with each bashism, measured against what bash and the other shells do.
# The probe script evaluates one construct per process, so a rejected construct cannot hide the others.
# Families I could run while writing this lab (dash 0.5.12 and 0.5.13.5, bash 3.2 and 5.3, zsh native
# and as sh, ksh93u+ 2012) are pinned exactly; yash, BusyBox ash, posh and mksh are checked against
# the union of the pinned outcomes until the matrix pins them.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/bashism-probe.sh"
}

# pin_table: one row per feature; columns are the shells pinned so far.
# REJECT means empty stdout and a non-zero status; "~" stands for a newline; "||" separates alternatives.
pin_table() {
  cat <<'TABLE'
feature;dash12;dash12deb;dash13;bash;zsh;zsh-sh;ksh93
dbracket;REJECT;REJECT;REJECT;result=match;result=match;result=match;result=match
subst;REJECT;REJECT;REJECT;result=bANana;result=bANana;result=bANana;result=bANana
substr;REJECT;REJECT;REJECT;result=ana;result=ana;result=ana;result=ana
upper;REJECT;REJECT;REJECT;result=BANANA;REJECT;REJECT;REJECT
array;REJECT;REJECT;REJECT;result=y;result=x;result=y;result=y
dollar-sq;result=5;result=5;result=3;result=3;result=3;result=3;result=3
brace;result={a,b};result={a,b};result={a,b};result=a b;result=a b;result={a,b};result=a b
procsub;REJECT;REJECT;REJECT;result=hi;result=hi;result=hi;result=hi
herestring;REJECT;REJECT;REJECT;result=hi;result=hi;result=hi;result=hi
amp-redir;out~result=;out~result=;out~result=;result=out;result=out;result=out;out~result=
source;result=;result=;result=;result=1;result=1;result=1;result=1
function-kw;REJECT;REJECT;REJECT;result=fn;result=fn;result=fn;result=fn
pipefail;REJECT;result=1;result=1;result=1;result=1;result=1;result=1
echo-e;result=6;result=6;result=6;result=3||result=6;result=3;result=3;result=3
arith-incr;REJECT;REJECT;REJECT;result=1 2;result=1 2;result=1 2;result=1 2
arith-pow;REJECT;REJECT;REJECT;result=8;result=8;result=8;result=8
test-eqeq;REJECT;REJECT;REJECT;result=eq;REJECT;result=eq;result=eq
random;result=;result=;result=;result=set;result=set;result=set;result=set
pipestatus;result=;result=;result=;result=set;result=;result=;result=
indirect;REJECT;REJECT;REJECT;result=val;REJECT;REJECT;result=n
fd10;result=hi 10;result=hi 10;result=hi 10;result=hi;result=hi 10;result=hi 10;result=hi 10
type-t;result=-t: not found~cd is a shell builtin;result=-t: not found~cd is a shell builtin;result=;result=builtin;result=;result=;result=
let;result=;result=;result=;result=3;result=3;result=3;result=3
local-list;12~result=unset;12~result=unset;12~result=unset;12~result=unset;12~result=unset;12~result=unset;~result=unset
nt-missing;result=false;result=true;result=true;result=true;result=false;result=false;result=true
caret;result=literal;result=literal;result=negates;result=negates;result=negates;result=negates;result=negates
printf-q;result=;result=;result=;result=a\ b;result=a\ b;result=a\ b;result='a b'
TABLE
}

# pin_column: print which column of pin_table describes the shell under test, or "unpinned".
# dash 0.5.13 is told apart from the 0.5.12 family by $'...', which no 0.5.12 build parses; inside the
# 0.5.12 family, Debian's package (0.5.12-7 and later) is told apart from upstream by set -o pipefail.
pin_column() {
  case $(lab_shell_family) in
    dash)
      # shellcheck disable=SC2016 # the expansion belongs to the shell under test
      run_lab_c "x=\$'a\\tb'; echo \"\${#x}\""
      if [ "$status" -eq 0 ] && [ "$output" = 3 ]; then
        echo dash13
      else
        run_lab_c 'set -o pipefail'
        if [ "$status" -eq 0 ]; then echo dash12deb; else echo dash12; fi
      fi
      ;;
    bash) echo bash ;;
    zsh) echo zsh ;;
    zsh-sh) echo zsh-sh ;;
    ksh93) echo ksh93 ;;
    yash | busybox | posh | mksh) echo unpinned ;;
    *) false ;;
  esac
}

# pin_value FEATURE COLUMN: print the table cell, with "~" turned into a newline.
pin_value() {
  local cell table
  table=$(pin_table)
  cell=$(awk -F';' -v f="$1" -v c="$2" '
    NR == 1 { for (i = 1; i <= NF; i++) if ($i == c) col = i; next }
    $1 == f { print $col }' <<<"$table")
  printf '%s' "${cell//\~/$'\n'}"
}

# all_values FEATURE: every distinct non-REJECT outcome pinned for FEATURE, separated by "||".
all_values() {
  local f=$1 col list=
  for col in dash12 dash12deb dash13 bash zsh zsh-sh ksh93; do
    v=$(pin_value "$f" "$col")
    [ "$v" = REJECT ] || list=$list${list:+||}$v
  done
  printf '%s' "$list"
}

# matches_any OUTPUT ALTERNATIVES: succeed when OUTPUT equals one "||" separated alternative.
matches_any() {
  local rest=$2 alt
  while :; do
    alt=${rest%%||*}
    [ "$1" = "$alt" ] && return 0
    case $rest in
      *'||'*) rest=${rest#*||} ;;
      *) return 1 ;;
    esac
  done
}

# check_feature FEATURE: run the probe and compare with the pinned outcome for this shell.
check_feature() {
  local feature=$1 col want family allowed
  col=$(pin_column)
  family=$(lab_shell_family)
  run_lab "$PROBE" "$feature" "$BATS_TEST_TMPDIR"
  if [ "$col" = unpinned ]; then
    # Not pinned yet: the shell must either reject cleanly or reproduce an outcome seen elsewhere.
    if [ -n "$output" ]; then
      allowed=$(all_values "$feature")
      matches_any "$output" "$allowed" || {
        echo "feature $feature: unexpected output <$output>" >&2
        return 1
      }
    fi
    return 0
  fi
  want=$(pin_value "$feature" "$col")
  if [ "$family" = bash ]; then
    # bash 3.2 predates case modification and, in POSIX mode, process substitution.
    case $(lab_shell_version) in
      3.*)
        [ "$feature" = upper ] && want=REJECT
        [ "$feature" = procsub ] && want='result=hi||result='
        ;;
      *) ;;
    esac
  fi
  if [ "$want" = REJECT ]; then
    [ "$status" -ne 0 ] || {
      echo "feature $feature: expected rejection, got status 0 and <$output>" >&2
      return 1
    }
    [ -z "$output" ] || {
      echo "feature $feature: expected no output, got <$output>" >&2
      return 1
    }
  else
    matches_any "$output" "$want" || {
      echo "feature $feature: want <$want> got <$output> (status $status)" >&2
      return 1
    }
  fi
}

@test "constructs dash rejects with a non-zero status and no output" {
  for f in dbracket subst substr array function-kw herestring arith-incr arith-pow test-eqeq indirect upper procsub; do
    check_feature "$f"
  done
}

@test "constructs dash accepts but turns into something else, without an error status" {
  for f in brace amp-redir fd10 source let random pipestatus type-t printf-q echo-e; do
    check_feature "$f"
  done
}

@test "local with several names is local in every name" {
  check_feature local-list
}

@test "behavior that changed between dash 0.5.12 and 0.5.13" {
  for f in pipefail dollar-sq nt-missing caret; do
    check_feature "$f"
  done
}

@test "the probe refuses an unknown feature name" {
  run_lab "$PROBE" no-such-feature "$BATS_TEST_TMPDIR"
  [ "$status" -eq 64 ]
  [ "$output" = "unknown feature: no-such-feature" ]
}

@test "a bad substitution is raised when the expansion runs, not when the line is parsed" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'if false; then echo "${x/a/b}"; fi; echo survived'
  case $(lab_shell_family) in
    dash | bash | zsh | zsh-sh | ksh93) [ "$status" -eq 0 ] && [ "$output" = survived ] ;;
    yash | busybox | posh | mksh) [ "$output" = survived ] || [ "$status" -ne 0 ] ;;
    *) false ;;
  esac
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'x=abc; echo "${x/a/b}"; echo after'
  case $(lab_shell_family) in
    dash)
      [ "$status" -eq 2 ]
      case $output in
        *"Bad substitution"*) ;;
        *) false ;;
      esac
      case $output in
        *after*) false ;;
        *) ;;
      esac
      ;;
    bash | zsh | zsh-sh | ksh93) [ "$status" -eq 0 ] && [ "$output" = $'bbc\nafter' ] ;;
    yash | busybox | posh | mksh) [ "$output" = $'bbc\nafter' ] || [ "$status" -ne 0 ] ;;
    *) false ;;
  esac
}

@test "echo processes backslash escapes in dash and the standard calls that behavior implementation-defined" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'x=$(echo "a\tb"); echo "${#x}"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    dash) [ "$output" = 3 ] ;;
    bash | zsh | zsh-sh | ksh93 | yash | busybox | posh | mksh) [ "$output" = 3 ] || [ "$output" = 4 ] ;;
    *) false ;;
  esac
  run_lab_c 'echo -n a; echo b'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    dash) [ "$output" = ab ] ;;
    bash | zsh | zsh-sh | ksh93 | yash | busybox | posh | mksh) [ "$output" = ab ] || [ "$output" = $'-n a\nb' ] ;;
    *) false ;;
  esac
}

@test "printf %b and printf %s behave the same in every shell" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'x=$(printf "%b" "a\tb"); echo "${#x}"; y=$(printf "%s" "a\tb"); echo "${#y}"'
  [ "$status" -eq 0 ]
  [ "$output" = $'3\n4' ]
}

@test "a numeric trap and kill -s work for the XSI signal numbers Debian Policy requires" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'trap "echo got" 15; kill -s TERM $$; echo after'
  [ "$status" -eq 0 ]
  [ "$output" = $'got\nafter' ]
}

@test "LINENO is the line of the command in the script" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'true
echo "$LINENO"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    dash)
      # Debian configures its dash with --disable-lineno, so $LINENO expands empty there.
      if [ "$(pin_column)" = dash12deb ]; then [ -z "$output" ]; else [ "$output" = 2 ]; fi
      ;;
    zsh | zsh-sh | ksh93) [ "$output" = 2 ] ;;
    bash)
      # bash 3.2 numbers the lines of a -c string from 0; bash 5 starts at 1.
      case $(lab_shell_version) in
        3.*) [ "$output" = 1 ] ;;
        *) [ "$output" = 2 ] ;;
      esac
      ;;
    yash | busybox | posh | mksh)
      case $output in
        *[!0-9]* | '') false ;;
        *) ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "a tilde inside PATH is expanded at command search by bash but not by dash" {
  mkdir -p "$BATS_TEST_TMPDIR/home/bin"
  printf '#!/bin/sh\necho found\n' >"$BATS_TEST_TMPDIR/home/bin/hello-tilde"
  chmod +x "$BATS_TEST_TMPDIR/home/bin/hello-tilde"
  export HOME="$BATS_TEST_TMPDIR/home"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'PATH="~/bin:$PATH"; hello-tilde'
  case $(lab_shell_family) in
    dash | zsh | zsh-sh | ksh93)
      [ "$status" -eq 127 ]
      ;;
    bash)
      # bash 3.2 searches the tilde form even in POSIX mode; bash 5 stops in POSIX mode.
      run_lab_c '[ -o posix ] && echo posix'
      posix=$output
      # shellcheck disable=SC2016 # the expansion belongs to the shell under test
      run_lab_c 'PATH="~/bin:$PATH"; hello-tilde'
      case $(lab_shell_version) in
        3.*) [ "$output" = found ] ;;
        *) if [ -n "$posix" ]; then [ "$status" -eq 127 ]; else [ "$output" = found ]; fi ;;
      esac
      ;;
    yash | busybox | posh | mksh) [ "$output" = found ] || [ "$status" -eq 127 ] ;;
    *) false ;;
  esac
}

@test "bash keeps its extensions when it runs in POSIX mode" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'set -o posix; [[ a == a ]] && echo accepted; x=banana; echo "${x/an/AN}"'
  case $(lab_shell_family) in
    bash) [ "$status" -eq 0 ] && [ "$output" = $'accepted\nbANana' ] ;;
    dash | zsh | zsh-sh | ksh93 | yash | busybox | posh | mksh) [ -n "$output" ] || [ "$status" -ne 0 ] ;;
    *) false ;;
  esac
}
