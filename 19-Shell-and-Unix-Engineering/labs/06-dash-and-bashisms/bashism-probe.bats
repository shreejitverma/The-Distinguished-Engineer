#!/usr/bin/env bats
# What dash does with each bashism, measured against what bash and the other shells do.
# The probe script evaluates one construct per process, so a rejected construct cannot hide the others.
# Every family in the shell matrix is pinned in pin_table: dash 0.5.12 (upstream and Debian) and
# 0.5.13.5, bash 3.2 to 5.3, zsh native and as sh, ksh93u+ 2012 and ksh93u+m 1.0.10, BusyBox ash 1.37,
# yash 2.58.1, mksh R59 and posh 0.14.1. Two cells depend on the system rather than the shell, and
# check_feature computes them: a shell with no [[ keyword runs an external [[ when PATH has one, and
# mksh and posh have no printf builtin, so printf %q is whatever the printf on PATH does.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/bashism-probe.sh"
}

# pin_table: one row per feature; columns are the shell families.
# REJECT means empty stdout and a non-zero status; "~" stands for a newline; "||" separates alternatives;
# EXTPRINTF means "result=" followed by what the external printf prints for %q.
pin_table() {
  cat <<'TABLE'
feature;dash12;dash12deb;dash13;bash;zsh;zsh-sh;ksh93;ksh93m;busybox;yash;mksh;posh
dbracket;REJECT;REJECT;REJECT;result=match;result=match;result=match;result=match;result=match;result=match;result=match;result=match;REJECT
subst;REJECT;REJECT;REJECT;result=bANana;result=bANana;result=bANana;result=bANana;result=bANana;result=bANana;result=bANana;result=bANana;REJECT
substr;REJECT;REJECT;REJECT;result=ana;result=ana;result=ana;result=ana;result=ana;result=ana;REJECT;result=ana;REJECT
upper;REJECT;REJECT;REJECT;result=BANANA;REJECT;REJECT;REJECT;REJECT;REJECT;REJECT;REJECT;REJECT
array;REJECT;REJECT;REJECT;result=y;result=x;result=y;result=y;result=y;REJECT;result=x;result=y;REJECT
dollar-sq;result=5;result=5;result=3;result=3;result=3;result=3;result=3;result=3;result=3;result=3;result=3;result=5
brace;result={a,b};result={a,b};result={a,b};result=a b;result=a b;result={a,b};result=a b;result=a b;result={a,b};result={a,b};result=a b;result={a,b}
procsub;REJECT;REJECT;REJECT;result=hi;result=hi;result=hi;result=hi;result=hi;result=hi;result=hi;REJECT;REJECT
herestring;REJECT;REJECT;REJECT;result=hi;result=hi;result=hi;result=hi;result=hi;REJECT;result=hi;result=hi;REJECT
amp-redir;out~result=;out~result=;out~result=;result=out;result=out;result=out;out~result=;result=out;result=out;out~result=;result=out;out~result=
source;result=;result=;result=;result=1;result=1;result=1;result=1;result=1;result=1;result=;result=1;result=
function-kw;REJECT;REJECT;REJECT;result=fn;result=fn;result=fn;result=fn;result=fn;result=fn;result=fn;result=fn;REJECT
pipefail;REJECT;result=1;result=1;result=1;result=1;result=1;result=1;result=1;result=1;result=1;result=1;REJECT
echo-e;result=6;result=6;result=6;result=3||result=6;result=3;result=3;result=3;result=3;result=3;result=6;result=3;result=6
arith-incr;REJECT;REJECT;REJECT;result=1 2;result=1 2;result=1 2;result=1 2;result=1 2;result=1 2;result=1 2;result=1 2;result=1 2
arith-pow;REJECT;REJECT;REJECT;result=8;result=8;result=8;result=8;result=8;result=8;REJECT;REJECT;REJECT
test-eqeq;REJECT;REJECT;REJECT;result=eq;REJECT;result=eq;result=eq;result=eq;result=eq;result=eq;result=eq;REJECT
random;result=;result=;result=;result=set;result=set;result=set;result=set;result=set;result=set;result=set;result=set;result=
pipestatus;result=;result=;result=;result=set;result=;result=;result=;result=;result=;result=;result=set;result=
indirect;REJECT;REJECT;REJECT;result=val;REJECT;REJECT;result=n;result=n;REJECT;REJECT;result=n;REJECT
fd10;result=hi 10;result=hi 10;result=hi 10;result=hi;result=hi 10;result=hi 10;result=hi 10;result=hi 10;result=hi;result=hi;result=hi 10;result=hi 10
type-t;result=-t: not found~cd is a shell builtin;result=-t: not found~cd is a shell builtin;result=;result=builtin;result=;result=;result=;result=builtin;result=cd;result=;result=;result=
let;result=;result=;result=;result=3;result=3;result=3;result=3;result=3;result=3;result=;result=3;result=
local-list;12~result=unset;12~result=unset;12~result=unset;12~result=unset;12~result=unset;12~result=unset;~result=unset;~result=unset;12~result=unset;12~result=unset;12~result=unset;12~result=unset
nt-missing;result=false;result=true;result=true;result=true;result=false;result=false;result=true;result=true;result=false;result=true;result=true;result=false
caret;result=literal;result=literal;result=negates;result=negates;result=negates;result=negates;result=negates;result=negates;result=negates;result=negates;result=literal;result=literal
printf-q;result=;result=;result=;result=a\ b;result=a\ b;result=a\ b;result='a b';result='a b';result=;result=;EXTPRINTF;EXTPRINTF
TABLE
}

# pin_column: print which column of pin_table describes the shell under test.
# dash 0.5.13 is told apart from the 0.5.12 family by $'...', which no 0.5.12 build parses; inside the
# 0.5.12 family, Debian's package (0.5.12-7 and later) is told apart from upstream by set -o pipefail.
# ksh93u+m is told apart from ksh93u+ 2012 by its version string.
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
    ksh93)
      case $(lab_shell_version) in
        *93u+m*) echo ksh93m ;;
        *) echo ksh93 ;;
      esac
      ;;
    bash | zsh | zsh-sh | busybox | yash | mksh | posh) lab_shell_family ;;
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
  local feature=$1 col want family ext
  col=$(pin_column)
  family=$(lab_shell_family)
  run_lab "$PROBE" "$feature" "$BATS_TEST_TMPDIR"
  [ -n "$col" ] || {
    echo "feature $feature: no pinned column for family $family" >&2
    return 1
  }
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
  # A shell without the [[ keyword looks [[ up on PATH like any command. Alpine's BusyBox installs a
  # [[ applet in /usr/bin, which does pattern matching for ==, so there dash "accepts" [[ silently.
  if [ "$feature" = dbracket ] && [ "$want" = REJECT ] && ext=$(type -P '[['); then
    case $(readlink "$ext") in
      *busybox) want=result=match ;;
      *)
        echo "feature $feature: unexpected external [[ at $ext" >&2
        return 1
        ;;
    esac
  fi
  if [ "$want" = EXTPRINTF ]; then
    # BusyBox printf rejects %q (status 1, no output); GNU coreutils printf quotes the argument.
    ext=$(env printf %q 'a b' 2>/dev/null) || ext=
    want="result=$ext"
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
      # Debian's packaging configures dash with --disable-lineno, so $LINENO expands empty in every
      # Debian-packaged dash, including Ubuntu 24.04's 0.5.12-6ubuntu5, which predates the pipefail
      # backport and so falls in the dash12 column: the packaging lineage decides, not the column.
      lineage=$(lab_dash_lineage)
      if [ "$lineage" = debian-patch ]; then [ -z "$output" ]; else [ "$output" = 2 ]; fi
      ;;
    zsh | zsh-sh | ksh93 | yash) [ "$output" = 2 ] ;;
    bash)
      # bash 3.2 and 4.4 number the lines of a -c string from 0; bash 5.1 and later start at 1.
      # (Measured on 3.2.57, 4.4.23, 5.1.16, 5.2.37 and 5.3; 5.0 is not in the matrix.)
      case $(lab_shell_version) in
        [34].*) [ "$output" = 1 ] ;;
        *) [ "$output" = 2 ] ;;
      esac
      ;;
    # BusyBox ash also numbers a -c string from 0.
    busybox) [ "$output" = 1 ] ;;
    # In mksh and posh (pdksh descendants) LINENO stays 0 on every line of a -c string.
    mksh | posh) [ "$output" = 0 ] ;;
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
