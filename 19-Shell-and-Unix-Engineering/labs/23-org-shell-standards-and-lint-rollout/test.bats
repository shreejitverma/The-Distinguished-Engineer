#!/usr/bin/env bats
# Bats lab for Org Shell Standards and Lint Rollout: the mechanisms a lint rollout rests on.
# Scripts under test: find-scripts.sh, pin-check.sh, ratchet.sh, directive-hygiene.sh, lint-gate.sh.
# Tests that call shellcheck or shfmt run the real tool, so a missing tool fails them (need_tool).

# shellcheck disable=SC2016 # run_lab_c code is single quoted on purpose; its expansions belong to the shell under test

setup() {
  load ../lib/lab
  export TMPDIR="$BATS_TEST_TMPDIR"
  # Keep every personal ShellCheck or shfmt configuration out of the picture.
  export HOME="$BATS_TEST_TMPDIR/home"
  export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/xdg"
  mkdir -p "$HOME" "$XDG_CONFIG_HOME"
  FIND="$BATS_TEST_DIRNAME/find-scripts.sh"
  PIN="$BATS_TEST_DIRNAME/pin-check.sh"
  RATCHET="$BATS_TEST_DIRNAME/ratchet.sh"
  HYGIENE="$BATS_TEST_DIRNAME/directive-hygiene.sh"
  GATE="$BATS_TEST_DIRNAME/lint-gate.sh"
  T="$BATS_TEST_TMPDIR"
}

# need_tool NAME: fail (never skip) when a tool the test needs is missing.
need_tool() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "missing tool: $1"
    return 1
  }
}

# write_file PATH LINE...: create PATH (and its directory) with one argument per line.
write_file() {
  local file=$1 dir
  shift
  dir=$(dirname "$file")
  mkdir -p "$dir"
  : >"$file"
  if [ "$#" -gt 0 ]; then
    printf '%s\n' "$@" >"$file"
  fi
}

# gcc_line FILE LINE CODE SEVERITY: print one `shellcheck -f gcc` finding line.
gcc_line() {
  printf '%s:%s:1: %s: message text [%s]\n' "$1" "$2" "$4" "$3"
}

# tab: a literal tab, for comparing tab-separated output.
tab=$(printf '\t')

# ----- ratchet.sh: counts keyed by (path, code), never by line -----

@test "ratchet snapshot counts per path and code, sorted, and ignores lines that are not findings" {
  {
    gcc_line a.sh 3 SC2086 note
    gcc_line a.sh 9 SC2086 note
    gcc_line a.sh 4 SC2034 warning
    gcc_line b.sh 1 SC2045 error
    echo 'In a.sh line 3:'
    echo 'not a finding [SC2086] but no position'
  } >"$T/findings"
  run_lab "$RATCHET" snapshot "$T/findings"
  [ "$status" -eq 0 ]
  [ "$output" = "a.sh${tab}SC2034${tab}1
a.sh${tab}SC2086${tab}2
b.sh${tab}SC2045${tab}1" ]
}

@test "ratchet check passes when the same findings only moved to other lines" {
  {
    gcc_line a.sh 3 SC2086 note
    gcc_line a.sh 9 SC2086 note
  } >"$T/old"
  {
    gcc_line a.sh 13 SC2086 note
    gcc_line a.sh 19 SC2086 note
  } >"$T/moved"
  run_lab "$RATCHET" snapshot "$T/old"
  printf '%s\n' "$output" >"$T/base"
  run_lab "$RATCHET" check "$T/base" "$T/moved"
  [ "$status" -eq 0 ]
  [ "$output" = "summary${tab}0 regressions${tab}0 improvements" ]
}

@test "ratchet check fails on one more finding of a known code, and names the counts" {
  gcc_line a.sh 3 SC2086 note >"$T/old"
  {
    gcc_line a.sh 3 SC2086 note
    gcc_line a.sh 8 SC2086 note
  } >"$T/new"
  run_lab "$RATCHET" snapshot "$T/old"
  printf '%s\n' "$output" >"$T/base"
  run_lab "$RATCHET" check "$T/base" "$T/new"
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "summary${tab}1 regressions${tab}0 improvements" ]
  [ "${lines[1]}" = "worse${tab}a.sh${tab}SC2086${tab}1 -> 2" ]
}

@test "ratchet check fails on a new code in a known file and on a finding in a new file" {
  gcc_line a.sh 3 SC2086 note >"$T/old"
  {
    gcc_line a.sh 3 SC2086 note
    gcc_line a.sh 4 SC2034 warning
    gcc_line c.sh 1 SC2045 error
  } >"$T/new"
  run_lab "$RATCHET" snapshot "$T/old"
  printf '%s\n' "$output" >"$T/base"
  run_lab "$RATCHET" check "$T/base" "$T/new"
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "new${tab}a.sh${tab}SC2034${tab}1" ]
  [ "${lines[1]}" = "new${tab}c.sh${tab}SC2045${tab}1" ]
  [ "${lines[2]}" = "summary${tab}2 regressions${tab}0 improvements" ]
}

@test "ratchet check passes on improvements and reports them (fewer findings, and a pair that is gone)" {
  {
    gcc_line a.sh 3 SC2086 note
    gcc_line a.sh 9 SC2086 note
    gcc_line b.sh 1 SC2045 error
  } >"$T/old"
  gcc_line a.sh 3 SC2086 note >"$T/new"
  run_lab "$RATCHET" snapshot "$T/old"
  printf '%s\n' "$output" >"$T/base"
  run_lab "$RATCHET" check "$T/base" "$T/new"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "better${tab}a.sh${tab}SC2086${tab}2 -> 1" ]
  [ "${lines[1]}" = "gone${tab}b.sh${tab}SC2045${tab}1 -> 0" ]
  [ "${lines[2]}" = "summary${tab}0 regressions${tab}2 improvements" ]
}

@test "an empty baseline file means every finding is new, and no findings against it pass" {
  : >"$T/base"
  gcc_line a.sh 3 SC2086 note >"$T/new"
  run_lab "$RATCHET" check "$T/base" "$T/new"
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "new${tab}a.sh${tab}SC2086${tab}1" ]
  : >"$T/none"
  run_lab "$RATCHET" check "$T/base" "$T/none"
  [ "$status" -eq 0 ]
}

@test "ratchet tighten writes the smaller baseline after an improvement and refuses after a regression" {
  {
    gcc_line a.sh 3 SC2086 note
    gcc_line a.sh 9 SC2086 note
  } >"$T/old"
  run_lab "$RATCHET" snapshot "$T/old"
  printf '%s\n' "$output" >"$T/base"
  gcc_line a.sh 3 SC2086 note >"$T/better"
  run_lab "$RATCHET" tighten "$T/base" "$T/better" "$T/base.next"
  [ "$status" -eq 0 ]
  next_baseline=$(cat "$T/base.next")
  [ "$next_baseline" = "a.sh${tab}SC2086${tab}1" ]
  {
    gcc_line a.sh 3 SC2086 note
    gcc_line a.sh 9 SC2086 note
    gcc_line a.sh 12 SC2086 note
  } >"$T/worse"
  run_lab "$RATCHET" tighten "$T/base" "$T/worse" "$T/base.refused"
  [ "$status" -eq 1 ]
  [ ! -e "$T/base.refused" ]
  [ ! -e "$T/base.refused.new" ]
}

@test "ratchet exits 2, not 0, when an input file cannot be read" {
  run_lab "$RATCHET" check "$T/missing-baseline" "$T/missing-findings"
  [ "$status" -eq 2 ]
  run_lab "$RATCHET" snapshot "$T/missing-findings"
  [ "$status" -eq 2 ]
  run_lab "$RATCHET" frobnicate
  [ "$status" -eq 2 ]
}

# ----- find-scripts.sh: coverage is decided by the shebang, not by the name -----

make_tree() {
  write_file "$T/repo/bin/deploy" '#!/usr/bin/env bash' 'echo deploy'
  write_file "$T/repo/bin/tool" '#!/usr/bin/env -S bash -eu' 'echo tool'
  write_file "$T/repo/bin/legacy" '#!/bin/sh' 'echo legacy'
  write_file "$T/repo/bin/zshy" '#!/usr/bin/env zsh' 'echo zshy'
  write_file "$T/repo/bin/render" '#!/usr/bin/env python3' 'print(1)'
  write_file "$T/repo/lib/util.sh" '#!/bin/sh' 'echo util'
  write_file "$T/repo/lib/frag.sh" 'echo "no shebang"'
  write_file "$T/repo/notes.txt" 'bash is a shell'
  write_file "$T/repo/.git/hooks/pre-commit" '#!/bin/sh' 'echo hook'
  : >"$T/repo/empty"
}

@test "find-scripts all lists extensionless scripts by shebang, looks through env, and skips .git, python, and plain files" {
  make_tree
  run_lab "$FIND" all "$T/repo"
  [ "$status" -eq 0 ]
  [ "$output" = "$T/repo/bin/deploy
$T/repo/bin/legacy
$T/repo/bin/tool
$T/repo/bin/zshy
$T/repo/lib/util.sh" ]
}

@test "a *.sh glob misses every extensionless script, which is the coverage hole find-scripts closes" {
  make_tree
  run_lab "$FIND" glob "$T/repo"
  [ "$status" -eq 0 ]
  [ "$output" = "$T/repo/lib/frag.sh
$T/repo/lib/util.sh" ]
  run_lab "$FIND" all "$T/repo"
  case $output in
    *"$T/repo/bin/deploy"*) ;;
    *) false ;;
  esac
}

@test "find-scripts unmarked lists only the .sh files with no shebang" {
  make_tree
  run_lab "$FIND" unmarked "$T/repo"
  [ "$status" -eq 0 ]
  [ "$output" = "$T/repo/lib/frag.sh" ]
}

@test "find-scripts exits 2 on an unknown mode or a missing directory" {
  run_lab "$FIND" bogus "$T"
  [ "$status" -eq 2 ]
  run_lab "$FIND" all "$T/does-not-exist"
  [ "$status" -eq 2 ]
}

# ----- pin-check.sh: one linter version everywhere -----

# fake_shellcheck PATH VERSION: write an executable that reports VERSION the way shellcheck --version does.
fake_shellcheck() {
  write_file "$1" '#!/bin/sh' 'printf "ShellCheck - shell script analysis tool\nversion: %s\nlicense: GNU General Public License, version 3\n" "'"$2"'"'
  chmod +x "$1"
}

@test "pin-check passes on the pinned version and fails on any other, naming both" {
  write_file "$T/pin" '# the one linter version' 'shellcheck=0.11.0'
  fake_shellcheck "$T/sc-0.11.0" 0.11.0
  fake_shellcheck "$T/sc-0.9.0" 0.9.0
  run_lab "$PIN" "$T/pin" "$T/sc-0.11.0"
  [ "$status" -eq 0 ]
  [ "$output" = "pin ok: shellcheck 0.11.0" ]
  run_lab "$PIN" "$T/pin" "$T/sc-0.9.0"
  [ "$status" -eq 1 ]
  [ "$output" = "pin mismatch: pinned 0.11.0, found 0.9.0" ]
}

@test "pin-check exits 2 when the pin file has no pin, the tool is missing, or the tool fails" {
  write_file "$T/pin" 'something=else'
  fake_shellcheck "$T/sc" 0.11.0
  run_lab "$PIN" "$T/pin" "$T/sc"
  [ "$status" -eq 2 ]
  write_file "$T/pin" 'shellcheck=0.11.0'
  run_lab "$PIN" "$T/pin" "$T/no-such-tool"
  [ "$status" -eq 2 ]
  write_file "$T/broken" '#!/bin/sh' 'exit 4'
  chmod +x "$T/broken"
  run_lab "$PIN" "$T/pin" "$T/broken"
  [ "$status" -eq 2 ]
}

@test "pin-check agrees with the real shellcheck when the pin is the version it reports" {
  need_tool shellcheck
  report=$(shellcheck --version)
  version=$(printf '%s\n' "$report" | awk '$1 == "version:" { print $2 }')
  [ -n "$version" ]
  write_file "$T/pin" "shellcheck=$version"
  run_lab "$PIN" "$T/pin"
  [ "$status" -eq 0 ]
  [ "$output" = "pin ok: shellcheck $version" ]
  write_file "$T/pin" "shellcheck=${version}.0.1"
  run_lab "$PIN" "$T/pin"
  [ "$status" -eq 1 ]
}

# ----- directive-hygiene.sh: suppressions carry a reason -----

@test "directive hygiene flags a bare disable and disable=all, and accepts a disable with a reason" {
  write_file "$T/x.sh" \
    '#!/bin/bash' \
    '# shellcheck disable=SC2086 # the glob is intended' \
    'echo $1' \
    '# shellcheck disable=SC2046' \
    'echo $(date)' \
    '# shellcheck disable=all # trust me' \
    'echo $2' \
    '# shellcheck disable=SC2086,SC2046 # both intended' \
    'echo $3 $(date)'
  run_lab "$HYGIENE" "$T/x.sh"
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = "$T/x.sh:4: no-reason: # shellcheck disable=SC2046" ]
  [ "${lines[1]}" = "$T/x.sh:6: disable-all: # shellcheck disable=all # trust me" ]
}

@test "directive hygiene ignores a comment that only mentions shellcheck and passes a clean file" {
  write_file "$T/y.sh" \
    '#!/bin/bash' \
    '# see shellcheck disable=SC2086 in the wiki' \
    '# shellcheck shell=bash' \
    'echo "$1"'
  run_lab "$HYGIENE" "$T/y.sh"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run_lab "$HYGIENE" "$T/does-not-exist.sh"
  [ "$status" -eq 2 ]
}

# ----- ShellCheck behavior a rollout depends on (real shellcheck) -----

@test "a -S warning floor hides SC2086, the unquoted-expansion finding, while -S info reports it" {
  need_tool shellcheck
  write_file "$T/cp.sh" '#!/bin/bash' 'src=$1' 'dst=$2' 'cp $src $dst'
  run_lab_c 'shellcheck --norc -S "$1" -f gcc "$2"' sh warning "$T/cp.sh"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run_lab_c 'shellcheck --norc -S "$1" -f gcc "$2"' sh info "$T/cp.sh"
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 2 ]
  case ${lines[0]} in
    *"[SC2086]") ;;
    *) false ;;
  esac
}

@test "ShellCheck exit statuses: 0 clean, 1 findings, 2 unreadable file, 3 bad flag, 4 bad format" {
  need_tool shellcheck
  write_file "$T/clean.sh" '#!/bin/sh' 'echo "$1"'
  write_file "$T/dirty.sh" '#!/bin/sh' 'echo $1'
  run_lab_c 'shellcheck --norc "$1"' sh "$T/clean.sh"
  [ "$status" -eq 0 ]
  run_lab_c 'shellcheck --norc "$1"' sh "$T/dirty.sh"
  [ "$status" -eq 1 ]
  run_lab_c 'shellcheck --norc "$1"' sh "$T/missing.sh"
  [ "$status" -eq 2 ]
  run_lab_c 'shellcheck --norc --no-such-flag "$1"' sh "$T/clean.sh"
  [ "$status" -eq 3 ]
  run_lab_c 'shellcheck --norc -f no-such-format "$1"' sh "$T/clean.sh"
  [ "$status" -eq 4 ]
}

@test "the nearest .shellcheckrc replaces the one above it: a team rc silently drops the org rc's disable" {
  need_tool shellcheck
  write_file "$T/org/.shellcheckrc" 'disable=SC2086'
  write_file "$T/org/a.sh" '#!/bin/bash' 'src=$1' 'dst=$2' 'cp $src $dst'
  write_file "$T/org/team/b.sh" '#!/bin/bash' 'src=$1' 'dst=$2' 'cp $src $dst'
  # org rc alone: both scripts are silent
  run_lab_c 'shellcheck -f gcc "$1" "$2"' sh "$T/org/a.sh" "$T/org/team/b.sh"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  # a team rc that sets something else is the only rc used for team/b.sh, so SC2086 is back there and nowhere else
  write_file "$T/org/team/.shellcheckrc" 'enable=quote-safe-variables'
  run_lab_c 'shellcheck -f gcc "$1"' sh "$T/org/a.sh"
  [ "$status" -eq 0 ]
  run_lab_c 'shellcheck -f gcc "$1"' sh "$T/org/team/b.sh"
  [ "$status" -eq 1 ]
  case $output in
    *"[SC2086]"*) ;;
    *) false ;;
  esac
  # repeating the disable in the team rc restores silence: nothing is inherited
  write_file "$T/org/team/.shellcheckrc" 'enable=quote-safe-variables' 'disable=SC2086'
  run_lab_c 'shellcheck -f gcc "$1"' sh "$T/org/team/b.sh"
  [ "$status" -eq 0 ]
}

@test "a repository rc shadows a personal ~/.shellcheckrc, so a repo with an rc lints the same on every laptop" {
  need_tool shellcheck
  write_file "$HOME/.shellcheckrc" 'disable=SC2086'
  write_file "$T/proj/.shellcheckrc" '# deliberately empty: its presence is what shadows the personal file'
  write_file "$T/proj/a.sh" '#!/bin/bash' 'src=$1' 'dst=$2' 'cp $src $dst'
  run_lab_c 'shellcheck -f gcc "$1"' sh "$T/proj/a.sh"
  [ "$status" -eq 1 ]
  case $output in
    *"[SC2086]"*) ;;
    *) false ;;
  esac
}

@test "ShellCheck accepts a trailing reason after a disable directive and the directive still suppresses" {
  need_tool shellcheck
  write_file "$T/reason.sh" '#!/bin/bash' '# shellcheck disable=SC2086 # the glob is intended' 'echo $1'
  write_file "$T/noreason.sh" '#!/bin/bash' 'echo $1'
  run_lab_c 'shellcheck --norc -f gcc "$1"' sh "$T/reason.sh"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run_lab_c 'shellcheck --norc -f gcc "$1"' sh "$T/noreason.sh"
  [ "$status" -eq 1 ]
}

# ----- lint-gate.sh end to end (real shellcheck) -----

make_repo() {
  write_file "$T/repo/.shellcheckrc" "# hermetic: no personal or ancestor rc applies"
  write_file "$T/repo/bin/deploy" '#!/usr/bin/env bash' 'src=$1' 'dst=$2' 'cp $src $dst'
  write_file "$T/repo/lib/util.sh" '#!/bin/sh' 'echo "$1"'
  write_file "$T/repo/lib/frag.sh" 'echo "$1"'
  write_file "$T/repo/README.md" '# not a script'
}

@test "gate snapshot covers an extensionless script and an unmarked .sh file, with paths relative to the repository" {
  need_tool shellcheck
  make_repo
  run_lab_c '${LAB_SHELL:-sh} "$1" snapshot "$2" 2>/dev/null' sh "$GATE" "$T/repo"
  [ "$status" -eq 0 ]
  [ "$output" = "bin/deploy${tab}SC2086${tab}2
lib/frag.sh${tab}SC2148${tab}1" ]
}

@test "gate check passes on an unchanged repository, also with a relative baseline path, and fails on a new finding" {
  need_tool shellcheck
  make_repo
  run_lab_c 'cd "$2" && ${LAB_SHELL:-sh} "$1" snapshot repo >base.txt 2>/dev/null' sh "$GATE" "$T"
  [ "$status" -eq 0 ]
  run_lab_c 'cd "$2" && ${LAB_SHELL:-sh} "$1" check repo base.txt 2>/dev/null' sh "$GATE" "$T"
  [ "$status" -eq 0 ]
  [ "$output" = "summary${tab}0 regressions${tab}0 improvements" ]
  printf '%s\n' 'rm $1' >>"$T/repo/bin/deploy"
  run_lab_c 'cd "$2" && ${LAB_SHELL:-sh} "$1" check repo base.txt 2>/dev/null' sh "$GATE" "$T"
  [ "$status" -eq 1 ]
  [ "${lines[1]}" = "worse${tab}bin/deploy${tab}SC2086${tab}2 -> 3" ]
}

@test "gate check ignores code that only moved and reports a fix as an improvement" {
  need_tool shellcheck
  make_repo
  run_lab_c '${LAB_SHELL:-sh} "$1" snapshot "$2" >"$3" 2>/dev/null' sh "$GATE" "$T/repo" "$T/base.txt"
  [ "$status" -eq 0 ]
  write_file "$T/repo/bin/deploy" '#!/usr/bin/env bash' '# a comment line' '# another comment line' 'src=$1' 'dst=$2' 'cp $src $dst'
  run_lab_c '${LAB_SHELL:-sh} "$1" check "$2" "$3" 2>/dev/null' sh "$GATE" "$T/repo" "$T/base.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "summary${tab}0 regressions${tab}0 improvements" ]
  write_file "$T/repo/bin/deploy" '#!/usr/bin/env bash' 'src=$1' 'dst=$2' 'cp "$src" "$dst"'
  run_lab_c '${LAB_SHELL:-sh} "$1" check "$2" "$3" 2>/dev/null' sh "$GATE" "$T/repo" "$T/base.txt"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "gone${tab}bin/deploy${tab}SC2086${tab}2 -> 0" ]
}

@test "gate exits 2, not 0, when ShellCheck itself fails, however the failure looks" {
  make_repo
  write_file "$T/base.txt"
  for code in 2 3 4 127; do
    write_file "$T/fake-sc" '#!/bin/sh' "exit $code"
    chmod +x "$T/fake-sc"
    run_lab_c 'SHELLCHECK="$3" ${LAB_SHELL:-sh} "$1" check "$2" "$4"' sh "$GATE" "$T/repo" "$T/fake-sc" "$T/base.txt"
    [ "$status" -eq 2 ]
    case $output in
      *"failed with status $code"*) ;;
      *) false ;;
    esac
  done
}

@test "gate exits 2 when it finds no scripts at all, because a gate that checks nothing must not pass" {
  write_file "$T/empty-repo/README.md" '# nothing here'
  write_file "$T/base.txt"
  run_lab_c '${LAB_SHELL:-sh} "$1" check "$2" "$3"' sh "$GATE" "$T/empty-repo" "$T/base.txt"
  [ "$status" -eq 2 ]
  case $output in
    *"found 0 shell scripts"*) ;;
    *) false ;;
  esac
}

@test "xargs folds a command's findings status 1 and failure status 4 into one status, so a gate must not batch ShellCheck through it" {
  write_file "$T/exitwith.sh" '#!/bin/sh' 'exit "$1"'
  chmod +x "$T/exitwith.sh"
  # control: run directly, the two statuses stay distinct
  run_lab_c '"$1" "$2" x' sh "$T/exitwith.sh" 1
  [ "$status" -eq 1 ]
  run_lab_c '"$1" "$2" x' sh "$T/exitwith.sh" 4
  [ "$status" -eq 4 ]
  # through xargs (POSIX XCU xargs: any status in 1-125 may be returned), both become the same non-zero status
  run_lab_c 'printf "x\n" | xargs "$1" "$2"' sh "$T/exitwith.sh" 1
  one=$status
  run_lab_c 'printf "x\n" | xargs "$1" "$2"' sh "$T/exitwith.sh" 4
  four=$status
  [ "$one" -ne 0 ]
  [ "$one" -eq "$four" ]
}

# ----- shfmt: the formatting half of a standard (real shfmt) -----

@test "shfmt reads indent from .editorconfig, and any printer flag turns the EditorConfig formatting off" {
  need_tool shfmt
  write_file "$T/fmt/.editorconfig" 'root = true' '[*]' 'indent_style = space' 'indent_size = 4'
  write_file "$T/fmt/four.sh" '#!/bin/sh' 'if true; then' '    echo hi' 'fi'
  run_lab_c 'cd "$1" && shfmt -d four.sh' sh "$T/fmt"
  [ "$status" -eq 0 ]
  run_lab_c 'cd "$1" && shfmt -d -i 2 four.sh' sh "$T/fmt"
  [ "$status" -eq 1 ]
  case $output in
    *"+  echo hi"*) ;;
    *) false ;;
  esac
}

@test "shfmt parses by the shebang: arrays under #!/bin/sh are a parse error, under #!/bin/bash they are fine" {
  need_tool shfmt
  write_file "$T/d/posix.sh" '#!/bin/sh' 'a=(1 2)'
  write_file "$T/d/bash.sh" '#!/bin/bash' 'a=(1 2)'
  run_lab_c 'shfmt -l "$1"' sh "$T/d/posix.sh"
  [ "$status" -eq 1 ]
  case $output in
    *"arrays are a"*) ;;
    *) false ;;
  esac
  run_lab_c 'shfmt -l "$1"' sh "$T/d/bash.sh"
  [ "$status" -eq 0 ]
}

@test "an EditorConfig ignore rule skips a directory when shfmt walks it, but not a file named directly, unless --apply-ignore" {
  need_tool shfmt
  write_file "$T/ig/.editorconfig" 'root = true' '[*]' 'indent_style = space' 'indent_size = 2' '[third_party/**]' 'ignore = true'
  write_file "$T/ig/good.sh" '#!/bin/sh' 'echo ok'
  write_file "$T/ig/third_party/t.sh" '#!/bin/sh' 'if true;then echo x;fi'
  run_lab_c 'cd "$1" && shfmt -l .' sh "$T/ig"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run_lab_c 'cd "$1" && shfmt -l third_party/t.sh' sh "$T/ig"
  [ "$status" -eq 1 ]
  [ "$output" = "third_party/t.sh" ]
  run_lab_c 'cd "$1" && shfmt -l --apply-ignore third_party/t.sh' sh "$T/ig"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
