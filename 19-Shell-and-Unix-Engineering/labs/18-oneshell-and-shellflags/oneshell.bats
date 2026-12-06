#!/usr/bin/env bats
# Tests for .ONESHELL and .SHELLFLAGS in GNU make 3.82 and later.
# make runs through run-make.sh under the shell under test; the makefiles in mk/ name bin/sh as SHELL,
# and bin/sh re-executes make's "SHELL FLAGS RECIPE" under LAB_SHELL, so the recipe shell is the shell under test.
# Code under test runs through run_lab SCRIPT or run_lab_c CODE via labs/lib/lab.bash.

setup() {
  load ../lib/lab
  LAB="$BATS_TEST_DIRNAME"
  MK="$LAB/mk"
  RUN="$LAB/run-make.sh"
  GEN="$LAB/gen-makefile.sh"
  export LAB_SHELL="${LAB_SHELL:-sh}"
  # Where no make is installed (the matrix images do not install it yet) every test is reported as
  # skipped with the reason, never as a pass; a make without the oneshell feature still fails (run-make.sh exits 99).
  command -v gmake >/dev/null 2>&1 || command -v make >/dev/null 2>&1 || skip "GNU make is not installed here"
  cd "$BATS_TEST_TMPDIR" || return 1
}

# make_at_least MAJOR MINOR PATCH: succeed when the GNU make that run-make.sh picks is that release or newer.
make_at_least() {
  local banner v major minor patch
  banner=$("$RUN" --version)
  v=${banner%%$'\n'*}
  v=${v#GNU Make }
  v=${v%% *}
  major=${v%%.*}
  v=${v#"$major"}
  v=${v#.}
  minor=${v%%.*}
  v=${v#"$minor"}
  v=${v#.}
  patch=${v%%.*}
  [ $((major * 10000 + minor * 100 + ${patch:-0})) -ge $(($1 * 10000 + $2 * 100 + $3)) ]
}

# kv LINE KEY: print the value of KEY=VALUE in LINE, up to the next space.
kv() {
  local rest=${1#*"$2"=}
  printf '%s\n' "${rest%% *}"
}

# has_line TEXT: succeed when one line of the last run's output is exactly TEXT.
has_line() {
  local line
  for line in "${lines[@]}"; do
    if [ "$line" = "$1" ]; then
      return 0
    fi
  done
  return 1
}

# no_line TEXT: succeed when no line of the last run's output is exactly TEXT (a bare ! does not fail a bats test).
no_line() {
  ! has_line "$1"
}

# count_lines_with TEXT: print how many lines of the last run's output contain TEXT.
count_lines_with() {
  local line n=0
  for line in "${lines[@]}"; do
    case $line in
      *"$1"*) n=$((n + 1)) ;;
      *) ;;
    esac
  done
  printf '%s\n' "$n"
}

# --- One shell per line versus one shell per recipe ---

@test "without .ONESHELL every recipe line gets its own shell: pids differ and neither cd nor variables carry over" {
  run_lab "$RUN" "$MK/state.mk"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  pid_a=$(kv "${lines[0]}" pid)
  pid_b=$(kv "${lines[1]}" pid)
  [ "$pid_a" != "$pid_b" ]
  actual=$(kv "${lines[0]}" x)
  [ "$actual" = "[1]" ]
  actual=$(kv "${lines[1]}" x)
  [ "$actual" = "[]" ]
  actual=$(kv "${lines[0]}" cwd)
  [ "$actual" = "/" ]
  here=$(cd "$BATS_TEST_TMPDIR" && pwd -P)
  actual=$(kv "${lines[1]}" cwd)
  [ "$actual" = "$here" ]
}

@test ".ONESHELL gives the whole recipe one shell: one pid, and cd and variables persist across lines" {
  run_lab "$RUN" "$MK/state.mk" ONE=1
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  pid_a=$(kv "${lines[0]}" pid)
  pid_b=$(kv "${lines[1]}" pid)
  [ "$pid_a" = "$pid_b" ]
  actual=$(kv "${lines[1]}" x)
  [ "$actual" = "[1]" ]
  actual=$(kv "${lines[1]}" cwd)
  [ "$actual" = "/" ]
}

@test ".ONESHELL is global: make --eval can switch it on for a makefile that never mentions it" {
  run_lab "$RUN" "$MK/state.mk" "--eval=.ONESHELL:"
  [ "$status" -eq 0 ]
  actual=$(kv "${lines[1]}" cwd)
  [ "$actual" = "/" ]
}

@test ".ONESHELL as a target with a prerequisite still applies to every recipe" {
  run_lab "$RUN" "$MK/global.mk"
  [ "$status" -eq 0 ]
  [ "$output" = "B cwd=/" ]
}

# --- The argument vector make builds ---

@test "make hands the shell either one line per invocation or the whole recipe as a single argument with its newline" {
  run_lab "$RUN" "$MK/argv.mk"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '2 args: <-c> <echo one>\n2 args: <-c> <echo two>')" ]
  run_lab "$RUN" "$MK/argv.mk" ONE=1
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '2 args: <-c> <echo one\necho two>')" ]
}

@test ".SHELLFLAGS is split into words ahead of the recipe operand" {
  run_lab "$RUN" "$MK/argv.mk" ONE=1 "FLAGS=-o pipefail -ec"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '4 args: <-o> <pipefail> <-ec> <echo one\necho two>')" ]
}

@test "which recipe lines make echoes: .ONESHELL echoes the whole recipe up front, with interior prefix characters removed" {
  run_lab "$RUN" "$MK/echo.mk"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'echo one\none\ntwo')" ]
  run_lab "$RUN" "$MK/echo.mk" ONE=1
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'echo one\necho two\none\ntwo')" ]
}

# --- Errors: -e, .POSIX, and the hyphen prefix ---

@test "under .ONESHELL a failure before the last line is invisible to make unless .SHELLFLAGS adds -e" {
  run_lab "$RUN" "$MK/failmid.mk"
  [ "$status" -eq 0 ]
  [ "$output" = "reached" ]
  run_lab "$RUN" "$MK/failmid.mk" FLAGS=-ec
  [ "$status" -eq 2 ]
  no_line reached
  [[ $output == *"Error 1"* ]]
}

@test ".POSIX makes -ec the default .SHELLFLAGS, so a .ONESHELL recipe stops at the first failure" {
  run_lab "$RUN" "$MK/failmid.mk" POSIX=1
  [ "$status" -eq 2 ]
  no_line reached
}

@test "a leading hyphen ignores the recipe's status, but with -ec the shell still stops at the failing command" {
  run_lab "$RUN" "$MK/failmid-dash.mk" FLAGS=-ec
  [ "$status" -eq 0 ]
  [[ $output == *"Error 1 (ignored)"* ]]
  no_line reached
}

@test "with .POSIX a recipe whose first line starts with a hyphen is run with -c from make 4.4.1, so the shell does not stop" {
  run_lab "$RUN" "$MK/failmid-dash.mk" POSIX=1
  [ "$status" -eq 0 ]
  if make_at_least 4 4 1; then
    [ "$output" = "reached" ]
  else
    # Up to 4.4 make passes the .POSIX default -ec whatever the prefix (make-4.3 src/job.c), so the
    # shell stops at false and make only ignores the status.
    [[ $output == *"Error 1 (ignored)"* ]]
    no_line reached
  fi
}

@test ".POSIX changes the default .SHELLFLAGS from -c to -ec, and .FEATURES advertises oneshell" {
  run_lab "$RUN" "$MK/posix.mk" defaults
  [ "$status" -eq 0 ]
  [ "$output" = "[-c] [oneshell]" ]
  run_lab "$RUN" "$MK/posix.mk" defaults POSIX=1
  [ "$status" -eq 0 ]
  [ "$output" = "[-ec] [oneshell]" ]
}

@test "with .POSIX one line that fails and continues is stopped by -e, while a hyphen line still continues from make 4.4.1" {
  run_lab "$RUN" "$MK/posix.mk" strict
  [ "$status" -eq 0 ]
  [ "$output" = "reached-strict" ]
  run_lab "$RUN" "$MK/posix.mk" strict POSIX=1
  [ "$status" -eq 2 ]
  no_line reached-strict
  run_lab "$RUN" "$MK/posix.mk" lenient POSIX=1
  [ "$status" -eq 0 ]
  if make_at_least 4 4 1; then
    [ "$output" = "reached-lenient" ]
  else
    # Before 4.4.1 the hyphen line also gets -ec: the shell stops and make ignores the error.
    [[ $output == *"Error 1 (ignored)"* ]]
    no_line reached-lenient
  fi
}

# --- Prefix characters and the SHELL value ---

@test "interior @ - + prefixes are removed only when the basename of SHELL is a known POSIX shell name" {
  run_lab "$RUN" "$MK/prefix.mk" "SH=$LAB/bin/sh"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'first\nsecond')" ]
  ln -s "$LAB/bin/sh" "$BATS_TEST_TMPDIR/notashell"
  run_lab "$RUN" "$MK/prefix.mk" "SH=$BATS_TEST_TMPDIR/notashell"
  [ "$status" -eq 2 ]
  has_line first
  no_line second
  [[ $output == *"@echo"* ]]
}

@test "SHELL with an argument works with one shell per line but fails with ENOENT under .ONESHELL" {
  run_lab "$RUN" "$MK/shellargs.mk"
  [ "$status" -eq 2 ]
  has_line hi
  no_line survived
  run_lab "$RUN" "$MK/shellargs.mk" ONE=1
  [ "$status" -eq 2 ]
  no_line hi
  [[ $output == *"No such file or directory"* ]]
}

@test "the SHELL environment variable is never the make variable, and only export SHELL sends the make value to recipes" {
  export SHELL=/nonexistent/envshell
  run_lab "$RUN" "$MK/shellvar.mk"
  [ "$status" -eq 0 ]
  [ "$output" = "make=sh env=/nonexistent/envshell" ]
  run_lab "$RUN" "$MK/shellvar.mk" EXPORT=1
  [ "$status" -eq 0 ]
  [ "$output" = "make=sh env=$LAB/bin/sh" ]
}

# --- .SHELLFLAGS contents ---

@test ".SHELLFLAGS without -c makes the shell read the recipe as a script file name, so nothing runs, except in ksh93" {
  run_lab "$RUN" "$MK/badflags.mk"
  case $(lab_shell_family) in
    ksh93)
      # ksh93 (93u+ 2012 and 93u+m 1.0.10) runs an operand that has no slash and names no file
      # as a command string, so the recipe runs after all and make sees success.
      [ "$status" -eq 0 ]
      read -r ran <ranfile
      [ "$ran" = ran ]
      ;;
    *)
      [ "$status" -ne 0 ]
      [ ! -e ranfile ]
      ;;
  esac
}

@test ".SHELLFLAGS -x traces the commands of a .ONESHELL recipe" {
  run_lab "$RUN" "$MK/flags.mk" FLAGS=-ec
  [ "$status" -eq 0 ]
  has_line reached
  actual=$(count_lines_with traced-marker)
  [ "$actual" -eq 1 ]
  run_lab "$RUN" "$MK/flags.mk" FLAGS=-xec
  [ "$status" -eq 0 ]
  has_line reached
  actual=$(count_lines_with traced-marker)
  [ "$actual" -eq 2 ]
}

@test ".SHELLFLAGS -o pipefail lets -e see a failing pipeline stage in shells that support it" {
  run_lab "$RUN" "$MK/flags.mk" FLAGS=-ec
  [ "$status" -eq 0 ]
  has_line reached
  run_lab "$RUN" "$MK/flags.mk" "FLAGS=-o pipefail -ec"
  pipefail_status=$status
  pipefail_output=$output
  # macOS /bin/ksh (ksh93u+ 2012) accepts -o pipefail but its -e does not act on a pipefail-only failure.
  family=$(lab_shell_family)
  version=$(lab_shell_version)
  errexit_sees_pipefail=yes
  if [ "$family" = ksh93 ]; then
    case $version in
      *93u+m*) ;;
      *) errexit_sees_pipefail=no ;;
    esac
  fi
  if [ "$errexit_sees_pipefail" = no ]; then
    [ "$pipefail_status" -eq 0 ]
    [[ $pipefail_output == *reached* ]]
    return 0
  fi
  # A shell without pipefail dies at startup, which gives make the same status 2.
  [ "$pipefail_status" -eq 2 ]
  [[ $pipefail_output != *reached* ]]
  run_lab_c "set -o pipefail"
  if [ "$status" -eq 0 ]; then
    [[ $pipefail_output == *"Error 1"* ]]
  fi
}

# --- What a single shell makes possible ---

@test "a target-specific .SHELLFLAGS adds -e for one target while the others keep -c" {
  run_lab "$RUN" "$MK/targetflags.mk" strict
  [ "$status" -eq 2 ]
  no_line reached-strict
  run_lab "$RUN" "$MK/targetflags.mk" loose
  [ "$status" -eq 0 ]
  [ "$output" = "reached-loose" ]
}

@test "a here-document spanning recipe lines works under .ONESHELL, make strips the indentation of interior lines for a POSIX-named SHELL, and it fails without .ONESHELL" {
  run_lab "$RUN" "$MK/heredoc.mk" ONE=1
  [ "$status" -eq 0 ]
  got=$(cat out.txt && echo x)
  got=${got%x}
  want=$(printf 'line one\ntwo spaces\ntwo tabs\nx')
  want=${want%x}
  [ "$got" = "$want" ]
  # A SHELL whose basename is not a known POSIX shell name keeps the spaces; make still drops one tab per line.
  ln -s "$LAB/bin/sh" "$BATS_TEST_TMPDIR/notashell"
  run_lab "$RUN" "$MK/heredoc.mk" ONE=1 "SH=$BATS_TEST_TMPDIR/notashell"
  [ "$status" -eq 0 ]
  got=$(cat out.txt && echo x)
  got=${got%x}
  want=$(printf 'line one\n  two spaces\ntwo tabs\nx')
  want=${want%x}
  [ "$got" = "$want" ]
  : >out.txt
  run_lab "$RUN" "$MK/heredoc.mk"
  [ "$status" -eq 2 ]
  [ ! -s out.txt ]
}

# --- make -n and $(MAKE) ---

@test "a \$(MAKE) reference anywhere in a .ONESHELL recipe makes make -n run the whole recipe" {
  run_lab "$RUN" "$MK/dashn.mk" -n
  [ "$status" -eq 0 ]
  [ ! -e marker ]
  run_lab "$RUN" "$MK/dashn.mk" -n REC=1
  [ "$status" -eq 0 ]
  [ -e marker ]
  has_line first
}

# --- Limits ---

@test "a recipe may have at most 65535 lines without .ONESHELL, and any number with it; before make 4.4 the count wraps" {
  # make's stack use grows with the number of recipe lines: Debian's GNU make 4.4.1 dies of SIGSEGV
  # from about 65462 lines under the default 8 MiB stack (arm64), so the soft stack limit is raised
  # to the hard limit to reach the line limit itself.
  hard=$(ulimit -H -s)
  ulimit -S -s "$hard"
  run_lab "$GEN" lines 65535 "$BATS_TEST_TMPDIR/ok.mk"
  [ "$status" -eq 0 ]
  run_lab "$RUN" "$BATS_TEST_TMPDIR/ok.mk"
  [ "$status" -eq 0 ]
  run_lab "$GEN" lines 65536 "$BATS_TEST_TMPDIR/over.mk"
  [ "$status" -eq 0 ]
  run_lab "$RUN" "$BATS_TEST_TMPDIR/over.mk"
  if make_at_least 4 4 0; then
    [ "$status" -eq 2 ]
    [[ $output == *"Recipe has too many lines (limit 65535)"* ]]
  else
    # make 4.3 counts the lines in an unsigned short (chop_commands, src/commands.c), so line 65536
    # wraps the index to 0 and the recipe ends up with no lines at all: make silently does nothing.
    [ "$status" -eq 0 ]
    [[ $output == *"'all' is up to date."* ]]
  fi
  run_lab "$GEN" lines 65536 one "$BATS_TEST_TMPDIR/one.mk"
  [ "$status" -eq 0 ]
  run_lab "$RUN" "$BATS_TEST_TMPDIR/one.mk"
  [ "$status" -eq 0 ]
}

@test "a .ONESHELL recipe is one execve argument, so it is bounded by the kernel's per-argument or total argument limit" {
  case $(uname -s) in
    Linux)
      # MAX_ARG_STRLEN is 32 pages (include/uapi/linux/binfmts.h)
      pagesize=$(getconf PAGESIZE)
      cap=$((32 * pagesize))
      ;;
    Darwin)
      # macOS bounds the total of argv and envp by ARG_MAX
      cap=$(getconf ARG_MAX)
      ;;
    *)
      false
      ;;
  esac
  run_lab "$GEN" bytes $((cap / 2)) "$BATS_TEST_TMPDIR/under.mk"
  [ "$status" -eq 0 ]
  run_lab "$RUN" "$BATS_TEST_TMPDIR/under.mk"
  [ "$status" -eq 0 ]
  run_lab "$GEN" bytes $((cap + 8192)) "$BATS_TEST_TMPDIR/over.mk"
  [ "$status" -eq 0 ]
  run_lab "$RUN" "$BATS_TEST_TMPDIR/over.mk"
  [ "$status" -eq 2 ]
  [[ $output == *"Argument list too long"* ]]
}
