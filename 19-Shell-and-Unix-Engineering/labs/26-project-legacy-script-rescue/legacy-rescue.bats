#!/usr/bin/env bats
# Tests for Project: A Legacy Script Rescue. The legacy script is the defective fixture, the rescued
# script is the deliverable, and characterize.sh is the harness that records what a script did.
# Code under test runs only through run_lab SCRIPT or run_lab_c CODE (labs/lib/lab.bash).

setup() {
  load ../lib/lab
  LEGACY="$BATS_TEST_DIRNAME/legacy-stage.sh"
  RESCUED="$BATS_TEST_DIRNAME/rescued-stage.sh"
  CHAR="$BATS_TEST_DIRNAME/characterize.sh"
  T="$BATS_TEST_TMPDIR"
  mkdir -p "$T/home" "$T/tmp" "$T/work" "$T/scratch"
  ERRFILE="$T/err"
  LC_ALL=C
  HOME="$T/home"
  TMPDIR="$T/tmp"
  export LC_ALL HOME TMPDIR ERRFILE
  unset STAGE_ROOT LIMIT
  cd "$T/work" || return 1
}

# mkfile PATH BYTES: create PATH holding exactly BYTES bytes of "x".
mkfile() {
  : >"$1"
  if [ "$2" -gt 0 ]; then
    awk -v n="$2" 'BEGIN { for (i = 0; i < n; i++) printf "x" }' >"$1"
  fi
}

# fixture DIR: DIR/src holds a.txt (6 bytes), b.txt (12), empty.txt (0), and ignore.dat (3); DIR/out is empty.
fixture() {
  mkdir -p "$1/src" "$1/out"
  printf 'alpha\n' >"$1/src/a.txt"
  printf 'bravo-bravo\n' >"$1/src/b.txt"
  : >"$1/src/empty.txt"
  printf 'abc' >"$1/src/ignore.dat"
}

# stage_run SCRIPT [ARG...]: run SCRIPT under the shell under test; stdout lands in $output, stderr in $ERRFILE.
stage_run() {
  # shellcheck disable=SC2016,SC2086 # the expansions belong to the shell under test; LAB_SHELL is split on spaces like lab.bash does
  run_lab_c 'exec "$@" 2>"$ERRFILE"' sh ${LAB_SHELL:-sh} "$@"
}

# run_char SCRIPT FIXTURE: print the characterization record of SCRIPT on FIXTURE (the harness runs under the shell under test).
run_char() {
  CHAR_TMP="$T/scratch"
  CHAR_SHELL="${LAB_SHELL:-sh}"
  export CHAR_TMP CHAR_SHELL
  run_lab "$CHAR" "$2" "$1"
}

# wc_pads: succeed when this wc pads its count with leading blanks (BSD and macOS), fail when it does not (GNU, BusyBox).
wc_pads() {
  local out
  printf 'x' >"$T/one-byte"
  out=$(wc -c <"$T/one-byte")
  case $out in
    ' '*) return 0 ;;
    *) return 1 ;;
  esac
}

# last_stage_in_parent: succeed when the shell under test runs the last stage of a pipeline in the current shell.
last_stage_in_parent() {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'unset zz; true | zz=1; echo "${zz-unset}"'
  [ "$status" -eq 0 ] && [ "$output" = 1 ]
}

# has TEXT NEEDLE: succeed when TEXT contains the fixed string NEEDLE (a plain command, so a failure stops the test on every bash).
has() {
  printf '%s\n' "$1" | grep -qF -- "$2"
}

# lacks TEXT NEEDLE: succeed when TEXT does not contain the fixed string NEEDLE.
lacks() {
  if printf '%s\n' "$1" | grep -qF -- "$2"; then
    return 1
  fi
}

# stage_dirs: print the staging directories left under $TMPDIR, one per line.
stage_dirs() {
  find "$TMPDIR" -name 'stage.*' -type d
}

@test "characterize.sh prints one normalized record of status, stderr, stdout, tree, and published files" {
  fixture "$T/fx"
  run_char "$RESCUED" "$T/fx"
  [ "$status" -eq 0 ]
  cat >"$T/expected" <<'EOF'
status: 0
stderr: empty
stdout:
staging in <SANDBOX>/tmp/stage.<ID>
skipping empty.txt
  a.txt 6
  b.txt 12
0 large files
staged 2 files, 18 bytes
tree:
out
out/MANIFEST
out/a.txt
out/b.txt
src
src/a.txt
src/b.txt
src/empty.txt
src/ignore.dat
tmp
files:
== out/MANIFEST
a.txt 6
b.txt 12
== out/a.txt
alpha
== out/b.txt
bravo-bravo
EOF
  expected=$(cat "$T/expected")
  [ "$output" = "$expected" ]
  leftovers=$(ls -A "$T/scratch")
  [ -z "$leftovers" ]
}

@test "characterize.sh records a failing script's exit status and a non-empty stderr" {
  fixture "$T/fx"
  printf '%s\n' "printf 'out\\n'" "printf 'oops\\n' >&2" 'exit 3' >"$T/fail.sh"
  run_char "$T/fail.sh" "$T/fx"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "status: 3" ]
  [ "${lines[1]}" = "stderr: non-empty" ]
  [ "${lines[2]}" = "stdout:" ]
  [ "${lines[3]}" = "out" ]
  [ "${lines[4]}" = "tree:" ]
}

@test "legacy and rescued print the same record on well-formed input, except where unquoted \$size matters" {
  fixture "$T/fx"
  run_char "$LEGACY" "$T/fx"
  legacy=$output
  run_char "$RESCUED" "$T/fx"
  rescued=$output
  family=$(lab_shell_family)
  if [ "$family" = zsh ] && wc_pads; then
    # Native zsh does not split "       6", so expr gets one padded operand and fails: the total is lost.
    has "$legacy" "stderr: non-empty"
    lacks "$legacy" "staged 2 files, 18 bytes"
    has "$rescued" "staged 2 files, 18 bytes"
  else
    # The only legitimate difference is the padding wc -c adds on BSD and macOS, so squeeze blanks first.
    squeezed_legacy=$(printf '%s\n' "$legacy" | tr -s ' ')
    squeezed_rescued=$(printf '%s\n' "$rescued" | tr -s ' ')
    [ "$squeezed_legacy" = "$squeezed_rescued" ]
    has "$legacy" "status: 0"
  fi
}

@test "legacy MANIFEST carries wc's padding where wc pads, and rescued never does" {
  fixture "$T/w"
  stage_run "$LEGACY" "$T/w/src" "$T/w/out"
  [ "$status" -eq 0 ]
  read -r legacy_line <"$T/w/out/MANIFEST"
  if wc_pads; then
    [ "$legacy_line" != "a.txt 6" ]
    case $legacy_line in
      "a.txt "*" 6") ;;
      *) false ;;
    esac
  else
    [ "$legacy_line" = "a.txt 6" ]
  fi
  fixture "$T/r"
  stage_run "$RESCUED" "$T/r/src" "$T/r/out"
  [ "$status" -eq 0 ]
  read -r rescued_line <"$T/r/out/MANIFEST"
  [ "$rescued_line" = "a.txt 6" ]
}

@test "legacy splits a file name with a space into two words and still exits 0" {
  mkdir -p "$T/w/src" "$T/w/out"
  mkfile "$T/w/src/ok.txt" 2
  mkfile "$T/w/src/my report.txt" 4
  stage_run "$LEGACY" "$T/w/src" "$T/w/out"
  [ "$status" -eq 0 ]
  [ -f "$T/w/out/ok.txt" ]
  [ ! -e "$T/w/out/my report.txt" ]
  [ -s "$ERRFILE" ]
}

@test "legacy: one file name that starts with a dash makes ls fail and silently stages nothing" {
  mkdir -p "$T/w/src" "$T/w/out"
  mkfile "$T/w/src/a.txt" 3
  mkfile "$T/w/src/-n.txt" 3
  stage_run "$LEGACY" "$T/w/src" "$T/w/out"
  [ "$status" -eq 0 ]
  [ "${lines[${#lines[@]} - 1]}" = "staged 0 files, 0 bytes" ]
  published=$(find "$T/w/out" -type f)
  [ -z "$published" ]
  [ -s "$ERRFILE" ]
}

@test "legacy: a relative OUTDIR stops meaning what it said after the script cd's into SRCDIR" {
  fixture "$T/w"
  cd "$T/w" || false
  stage_run "$LEGACY" src out
  [ "$status" -eq 0 ]
  has "$output" "staged 2 files,"
  published=$(find "$T/w/out" -type f)
  [ -z "$published" ]
  [ -s "$ERRFILE" ]
}

@test "legacy: when the staging directory cannot be created, rm -rf * deletes the source reports" {
  fixture "$T/w"
  STAGE_ROOT="$T/w/does-not-exist/root"
  export STAGE_ROOT
  stage_run "$LEGACY" "$T/w/src" "$T/w/out"
  [ "$status" -eq 0 ]
  [ ! -e "$T/w/src/a.txt" ]
  [ ! -e "$T/w/src/b.txt" ]
  [ ! -e "$T/w/src/ignore.dat" ]
  [ -s "$ERRFILE" ]
}

@test "legacy: the predictable stage.PID name lets a planted symlink redirect the manifest append" {
  fixture "$T/w"
  printf 'precious\n' >"$T/victim"
  STAGE_ROOT="$T/tmp"
  VICTIM="$T/victim"
  export STAGE_ROOT VICTIM
  # exec keeps the pid, so the code below plants stage.$$ for the very pid the script will use.
  # shellcheck disable=SC2016,SC2086 # the expansions belong to the shell under test; LAB_SHELL is split on spaces
  run_lab_c 'mkdir "$STAGE_ROOT/stage.$$" && ln -s "$VICTIM" "$STAGE_ROOT/stage.$$/MANIFEST" && exec "$@" 2>"$ERRFILE"' sh ${LAB_SHELL:-sh} "$LEGACY" "$T/w/src" "$T/w/out"
  [ "$status" -eq 0 ]
  read -r first <"$T/victim"
  [ "$first" = precious ]
  appended=$(grep -c '^a.txt ' "$T/victim")
  [ "$appended" -eq 1 ]
  appended=$(grep -c '^b.txt ' "$T/victim")
  [ "$appended" -eq 1 ]
}

@test "legacy: with no arguments, cd goes to HOME and the script stages whatever is there" {
  mkfile "$HOME/notes.txt" 5
  stage_run "$LEGACY"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "  notes.txt 5" ]
  has "${lines[3]}" "staged 1 files,"
}

@test "legacy: a missing SRCDIR makes the script process the current directory and exit 0" {
  mkdir -p "$T/w/out"
  mkfile "$T/work/decoy.txt" 7
  stage_run "$LEGACY" "$T/nonexistent" "$T/w/out"
  [ "$status" -eq 0 ]
  [ -f "$T/w/out/decoy.txt" ]
  [ -s "$ERRFILE" ]
}

@test "legacy: a failed publish is reported as staged and the exit status is still 0" {
  fixture "$T/w"
  stage_run "$LEGACY" "$T/w/src" "$T/nonexistent"
  [ "$status" -eq 0 ]
  has "${lines[${#lines[@]} - 1]}" "staged 2 files,"
  [ ! -e "$T/nonexistent" ]
  [ -s "$ERRFILE" ]
}

@test "legacy: read without -r and echo mangle a backslash in a file name" {
  mkdir -p "$T/w/src" "$T/w/out"
  mkfile "$T/w/src/a\\b.txt" 5
  mkfile "$T/w/src/z.txt" 2
  stage_run "$LEGACY" "$T/w/src" "$T/w/out"
  [ "$status" -eq 0 ]
  # The file itself is published under its real name, but the listing never prints it.
  [ -f "$T/w/out/a\\b.txt" ]
  case $output in
    *'a\b.txt'*) false ;;
    *) true ;;
  esac
  has "$output" "  z.txt 2"
}

@test "legacy: a counter changed inside the pipeline loop is lost unless the last stage runs in the shell" {
  fixture "$T/w"
  LIMIT=5
  export LIMIT
  if last_stage_in_parent; then
    expected="2 large files"
  else
    expected="0 large files"
  fi
  stage_run "$LEGACY" "$T/w/src" "$T/w/out"
  [ "$status" -eq 0 ]
  [ "${lines[4]}" = "$expected" ]
}

@test "the last pipeline stage runs in the current shell in ksh93 and native zsh and in a subshell in the sources checked" {
  family=$(lab_shell_family)
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'unset zz; true | zz=1; echo "${zz-unset}"'
  [ "$status" -eq 0 ]
  case $family in
    # dash evalpipe(), BusyBox ash evalpipe() fork every stage; bash does unless lastpipe is set;
    # zsh execcmd_exec() forks the last stage of a multi-stage pipeline when emulating sh.
    bash | dash | busybox | zsh-sh) [ "$output" = unset ] ;;
    # ksh93 sh.1 lists "all elements of a pipeline except the last" as subshells; native zsh keeps it.
    ksh93 | zsh) [ "$output" = 1 ] ;;
    # BashFAQ/024 says yash and the pdksh-derived shells (mksh) fork a loop that is part of a pipeline; posh is measured in the shell-matrix image, not read in source.
    mksh | yash | posh) [ "$output" = unset ] ;;
    *) false ;;
  esac
}

@test "characterization diff on hostile input is the list of behavior changes" {
  mkdir -p "$T/hx/src" "$T/hx/out"
  mkfile "$T/hx/src/ok.txt" 2
  mkfile "$T/hx/src/my report.txt" 4
  run_char "$LEGACY" "$T/hx"
  printf '%s\n' "$output" >"$T/legacy.record"
  run_char "$RESCUED" "$T/hx"
  printf '%s\n' "$output" >"$T/rescued.record"
  # The two fixture files have no final newline, and the record says so instead of gluing the next header on.
  grep -qF 'No newline at end of file' "$T/rescued.record"
  run diff "$T/legacy.record" "$T/rescued.record"
  [ "$status" -eq 1 ]
  # GNU and BSD diff default to the traditional format ("> " for an added line).
  # BusyBox diff implements only unified diffs ("+" with no space).
  case $output in
    ---*)
      has "$output" "+out/my report.txt"
      has "$output" "+staged 2 files, 6 bytes"
      ;;
    *)
      has "$output" "> out/my report.txt"
      has "$output" "> staged 2 files, 6 bytes"
      ;;
  esac
}

@test "rescued: well-formed input gives the legacy stdout, published files, and a clean TMPDIR" {
  fixture "$T/w"
  stage_run "$RESCUED" "$T/w/src" "$T/w/out"
  [ "$status" -eq 0 ]
  has "${lines[0]}" "staging in $T/tmp/stage."
  [ "${lines[1]}" = "skipping empty.txt" ]
  [ "${lines[2]}" = "  a.txt 6" ]
  [ "${lines[3]}" = "  b.txt 12" ]
  [ "${lines[4]}" = "0 large files" ]
  [ "${lines[5]}" = "staged 2 files, 18 bytes" ]
  [ "${#lines[@]}" -eq 6 ]
  [ ! -s "$ERRFILE" ]
  published=$(ls -A "$T/w/out")
  expected=$(printf 'MANIFEST\na.txt\nb.txt')
  [ "$published" = "$expected" ]
  left=$(stage_dirs)
  [ -z "$left" ]
}

@test "rescued: names with a space, a leading dash, brackets, and a backslash are staged byte for byte" {
  mkdir -p "$T/w/src" "$T/w/out"
  mkfile "$T/w/src/-n.txt" 3
  mkfile "$T/w/src/[x].txt" 4
  mkfile "$T/w/src/a\\b.txt" 5
  mkfile "$T/w/src/my report.txt" 6
  mkfile "$T/w/src/ok.txt" 2
  stage_run "$RESCUED" "$T/w/src" "$T/w/out"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "  -n.txt 3" ]
  [ "${lines[2]}" = "  [x].txt 4" ]
  [ "${lines[3]}" = '  a\b.txt 5' ]
  [ "${lines[4]}" = "  my report.txt 6" ]
  [ "${lines[5]}" = "  ok.txt 2" ]
  [ "${lines[6]}" = "0 large files" ]
  [ "${lines[7]}" = "staged 5 files, 20 bytes" ]
  published=$(ls -A "$T/w/out")
  expected=$(printf '%s\n' '-n.txt' 'MANIFEST' '[x].txt' 'a\b.txt' 'my report.txt' 'ok.txt')
  [ "$published" = "$expected" ]
  size=$(wc -c <"$T/w/out/my report.txt")
  [ "$((size + 0))" -eq 6 ]
}

@test "rescued: the large-file counter survives because the loop reads the manifest by redirection" {
  fixture "$T/w"
  LIMIT=5
  export LIMIT
  stage_run "$RESCUED" "$T/w/src" "$T/w/out"
  [ "$status" -eq 0 ]
  [ "${lines[4]}" = "2 large files" ]
  LIMIT=6
  stage_run "$RESCUED" "$T/w/src" "$T/w/out"
  [ "$status" -eq 0 ]
  [ "${lines[4]}" = "1 large files" ]
}

@test "rescued: bad usage exits 2 with a usage line, and a bad option does too" {
  stage_run "$RESCUED"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  grep -q '^usage: stage.sh' "$ERRFILE"
  stage_run "$RESCUED" -x "$T/w/src" "$T/w/out"
  [ "$status" -eq 2 ]
  grep -q '^usage: stage.sh' "$ERRFILE"
}

@test "rescued: a missing SRCDIR or OUTDIR exits 1 before any staging and leaves nothing behind" {
  fixture "$T/w"
  stage_run "$RESCUED" "$T/nonexistent" "$T/w/out"
  [ "$status" -eq 1 ]
  grep -q 'not a directory' "$ERRFILE"
  stage_run "$RESCUED" "$T/w/src" "$T/nonexistent"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -q 'not a directory' "$ERRFILE"
  left=$(stage_dirs)
  [ -z "$left" ]
  [ -f "$T/w/src/a.txt" ]
}

@test "rescued: when the staging directory cannot be created it exits 1 and the source reports survive" {
  fixture "$T/w"
  STAGE_ROOT="$T/w/does-not-exist/root"
  export STAGE_ROOT
  stage_run "$RESCUED" "$T/w/src" "$T/w/out"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  grep -q 'cannot create a staging directory' "$ERRFILE"
  [ -f "$T/w/src/a.txt" ]
  [ -f "$T/w/src/b.txt" ]
  [ -f "$T/w/src/ignore.dat" ]
}

@test "rescued: a planted stage.PID directory and symlink do not redirect anything" {
  fixture "$T/w"
  printf 'precious\n' >"$T/victim"
  STAGE_ROOT="$T/tmp"
  VICTIM="$T/victim"
  export STAGE_ROOT VICTIM
  # shellcheck disable=SC2016,SC2086 # the expansions belong to the shell under test; LAB_SHELL is split on spaces
  run_lab_c 'mkdir "$STAGE_ROOT/stage.$$" && ln -s "$VICTIM" "$STAGE_ROOT/stage.$$/MANIFEST" && exec "$@" 2>"$ERRFILE"' sh ${LAB_SHELL:-sh} "$RESCUED" "$T/w/src" "$T/w/out"
  [ "$status" -eq 0 ]
  contents=$(cat "$T/victim")
  [ "$contents" = precious ]
  [ -f "$T/w/out/a.txt" ]
}

@test "rescued: -k keeps a staging directory that only the owner can enter, and the default removes it" {
  fixture "$T/w"
  umask 022
  stage_run "$RESCUED" -k "$T/w/src" "$T/w/out"
  [ "$status" -eq 0 ]
  kept=$(stage_dirs)
  [ -d "$kept" ]
  count=$(printf '%s\n' "$kept" | wc -l)
  [ "$((count + 0))" -eq 1 ]
  modes=$(ls -ld "$kept")
  # macOS appends "@" or "+" to the mode field for extended attributes or ACLs, so keep the first ten characters.
  mode=$(printf '%.10s' "${modes%% *}")
  [ "$mode" = "drwx------" ]
  [ -f "$kept/MANIFEST" ]
  rm -rf "$kept"
  stage_run "$RESCUED" "$T/w/src" "$T/w/out"
  [ "$status" -eq 0 ]
  left=$(stage_dirs)
  [ -z "$left" ]
}

@test "rescued: a file name containing a newline is refused, nothing is published, and the stage is cleaned up" {
  mkdir -p "$T/w/src" "$T/w/out"
  nl=$(printf '\nx')
  nl=${nl%x}
  mkfile "$T/w/src/a${nl}b.txt" 3
  mkfile "$T/w/src/c.txt" 3
  stage_run "$RESCUED" "$T/w/src" "$T/w/out"
  [ "$status" -eq 1 ]
  grep -q 'newline' "$ERRFILE"
  published=$(find "$T/w/out" -type f)
  [ -z "$published" ]
  left=$(stage_dirs)
  [ -z "$left" ]
}

@test "rescued: a source with no matching files stages nothing, publishes nothing, and exits 0" {
  mkdir -p "$T/w/src" "$T/w/out"
  mkfile "$T/w/src/a.dat" 3
  stage_run "$RESCUED" "$T/w/src" "$T/w/out"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "0 large files" ]
  [ "${lines[2]}" = "staged 0 files, 0 bytes" ]
  [ ! -s "$ERRFILE" ]
  published=$(find "$T/w/out" -type f)
  [ -z "$published" ]
}

@test "rescued: a non-numeric LIMIT is rejected with exit 1" {
  fixture "$T/w"
  LIMIT=abc
  export LIMIT
  stage_run "$RESCUED" "$T/w/src" "$T/w/out"
  [ "$status" -eq 1 ]
  grep -q 'LIMIT must be' "$ERRFILE"
}

@test "rescued: a relative OUTDIR keeps its meaning after the cd into SRCDIR" {
  fixture "$T/w"
  cd "$T/w" || false
  stage_run "$RESCUED" src out
  [ "$status" -eq 0 ]
  [ -f "$T/w/out/a.txt" ]
  [ -f "$T/w/out/MANIFEST" ]
}

@test "CDPATH sends the legacy cd to another directory, and rescued ignores it" {
  mkdir -p "$T/w/src" "$T/w/out" "$T/other/src"
  printf 'alpha\n' >"$T/w/src/a.txt"
  mkfile "$T/other/src/decoy.txt" 7
  cd "$T/w" || false
  CDPATH="$T/other"
  export CDPATH
  stage_run "$LEGACY" src out
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    # Native zsh tries the working directory before cdpath (observed with zsh 5.9.2); zsh --emulate sh follows POSIX.
    zsh)
      has "$output" "  a.txt 6"
      lacks "$output" "decoy.txt"
      ;;
    # POSIX.1-2024 cd, step 5: a relative operand is searched in CDPATH before the working directory.
    bash | zsh-sh | dash | ksh93 | busybox | mksh | yash | posh)
      has "$output" "  decoy.txt 7"
      lacks "$output" "a.txt"
      ;;
    *) false ;;
  esac
  stage_run "$RESCUED" src out
  [ "$status" -eq 0 ]
  has "$output" "  a.txt 6"
  lacks "$output" "decoy.txt"
  [ -f "$T/w/out/a.txt" ]
}
