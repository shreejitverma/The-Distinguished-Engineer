#!/usr/bin/env bats
# make_recipe.bats: prove how GNU make turns a recipe line into a process.
# The probe writes a tiny Makefile per mechanism; the shell under test (LAB_SHELL) both runs the
# probe script and, where a test passes it as the recipe shell, runs the recipe lines.
# Set LAB_MAKE to test another GNU make (default: make). The lab needs GNU make 3.81 or newer.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/make_probe.sh"
  MAKE_CMD=${LAB_MAKE:-make}
  RSHELL=${LAB_SHELL:-sh}
  W="$BATS_TEST_TMPDIR/w"
  mkdir -p "$W"
  # Where make is absent (the matrix images do not install it yet) every test is reported as skipped
  # with the reason, never as a pass; a make that is present but not GNU make still fails below.
  MAKE_PATH=$(command -v "$MAKE_CMD") || skip "GNU make is not installed here ($MAKE_CMD not found on PATH; install make or set LAB_MAKE)"
  MAKE_VERSION=$("$MAKE_CMD" --version 2>&1)
  MAKE_VERSION=${MAKE_VERSION%%$'\n'*}
  [[ $MAKE_VERSION == "GNU Make "* ]] || {
    printf 'make_recipe.bats: %s is not GNU make: %s\n' "$MAKE_CMD" "$MAKE_VERSION" >&2
    return 1
  }
}

# make_381: succeed when the make under test is GNU make 3.81 (macOS ships it), which predates .SHELLFLAGS and the .POSIX -e rule.
make_381() {
  [[ $MAKE_VERSION == "GNU Make 3.81"* ]]
}

# make_at_least MAJOR MINOR PATCH: succeed when the GNU make under test is that release or newer ("GNU Make 4.3" is 4.3.0).
make_at_least() {
  local v=${MAKE_VERSION#GNU Make } major minor patch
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

# make_apple: succeed when the make under test is Apple's /usr/bin/make; its job.c lacks the 2005 POSIX backslash-newline change that the upstream 3.81 release has.
make_apple() {
  make_381 && [[ $MAKE_PATH == /usr/bin/make ]]
}

@test "each recipe line runs in its own shell: cd and assignments do not carry over" {
  run_lab "$PROBE" lines "$W" "$RSHELL"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "cwd-after-cd-line=${W##*/}" ]
  [ "${lines[1]}" = "x-after-assignment-line=[]" ]
  [ "${lines[2]}" = "joined-line-cwd=sub" ]
  [ "${lines[3]}" = "distinct-shell-pids=2" ]
  [ "${lines[4]}" = "status=0" ]
}

@test "make expands single-dollar names itself and only exported or command-line variables reach the environment" {
  run_lab "$PROBE" env "$W"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "plain make=from-makefile shell=[]" ]
  [ "${lines[1]}" = "exported make=from-makefile shell=[from-makefile]" ]
  [ "${lines[2]}" = "cmdline make=from-command-line shell=[from-command-line]" ]
  [ "${lines[3]}" = "makelevel=[1]" ]
  [ "${lines[4]}" = "sub-make makelevel=[2] cmdvar=[from-command-line]" ]
  [ "${lines[5]}" = "status=0" ]
}

@test "the at, minus, and plus prefixes change echo, error handling, and nothing else" {
  run_lab "$PROBE" prefixes "$W"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "echo plain" ]
  [ "${lines[1]}" = "plain" ]
  [ "${lines[2]}" = "silent" ]
  [ "${lines[3]}" = "false" ]
  [[ ${lines[4]} == *"Error 1 (ignored)" ]]
  [ "${lines[5]}" = "echo plus" ]
  [ "${lines[6]}" = "plus" ]
  [[ ${lines[7]} == "echo "*" > marker" ]]
  [ "${lines[8]}" = "status=0" ]
  [ "${lines[9]}" = "marker=present" ]
}

@test "under -n every line is printed, @ lines included, and only plus and make-expanding lines run" {
  run_lab "$PROBE" dryrun "$W"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "echo plain" ]
  [ "${lines[1]}" = "echo silent" ]
  [ "${lines[2]}" = "false" ]
  [ "${lines[3]}" = "echo plus" ]
  [ "${lines[4]}" = "plus" ]
  [[ ${lines[5]} == "echo "*" > marker" ]]
  [ "${lines[6]}" = "status=0" ]
  [ "${lines[7]}" = "marker=present" ]
}

@test "the default shell flags are -c and a recipe line keeps going after a failed command" {
  run_lab "$PROBE" errexit "$W" "$RSHELL" plain
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "reached" ]
  [ "${lines[1]}" = "status=0" ]
  if make_381; then
    [ "${lines[2]}" = "shellflags=[]" ]
  else
    [ "${lines[2]}" = "shellflags=[-c]" ]
  fi
  [ "${lines[3]}" = "status=0" ]
}

@test "the .POSIX target makes make pass -e to the shell, except for lines whose errors are ignored" {
  run_lab "$PROBE" errexit "$W" "$RSHELL" posix
  [ "$status" -eq 0 ]
  if make_381; then
    # GNU make 3.81 predates the POSIX.1-2008 rule: .POSIX changes nothing about -e.
    [ "${lines[0]}" = "reached" ]
    [ "${lines[1]}" = "status=0" ]
    [ "${lines[2]}" = "shellflags=[]" ]
  else
    [[ ${lines[0]} == *"Error 1" ]]
    [ "${lines[1]}" = "status=2" ]
    [ "${lines[2]}" = "shellflags=[-ec]" ]
  fi

  run_lab "$PROBE" errexit "$W" "$RSHELL" ignore
  [ "$status" -eq 0 ]
  if make_381 || make_at_least 4 4 1; then
    # construct_command_argv picks -c for a line whose errors are ignored (make-4.4.1 src/job.c).
    [ "${lines[0]}" = "reached" ]
    [ "${lines[1]}" = "status=0" ]
  else
    # 3.82 to 4.4 pass .SHELLFLAGS, -ec under .POSIX, to every line: the shell stops at false and
    # make ignores the status it was told to ignore (make-4.3 src/job.c, Ubuntu 24.04's make).
    [[ ${lines[0]} == *"Error 1 (ignored)" ]]
    [ "${lines[1]}" = "status=0" ]
  fi
}

@test "a non-default .SHELLFLAGS is placed verbatim before the command string" {
  run_lab "$PROBE" shellflags "$W" "$RSHELL"
  [ "$status" -eq 0 ]
  if make_381; then
    [ "${lines[0]}" = "[]" ]
    [ "${lines[1]}" = "status=0" ]
  else
    [[ $output == *"Error "* ]]
    [[ $output != *"[]"* ]]
    [[ $output == *"status=2" ]]
  fi
}

@test "SHELL is never read from the environment and a makefile SHELL reaches children only when exported" {
  run_lab "$PROBE" shellvar "$W" "" unset
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "make=/bin/sh env=/nonexistent/env-shell" ]
  [ "${lines[1]}" = "status=0" ]

  mkdir "$W/b" "$W/c"
  run_lab "$PROBE" shellvar "$W/b" "" assigned
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "make=/bin/sh env=/nonexistent/env-shell" ]

  run_lab "$PROBE" shellvar "$W/c" "" exported
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "make=/bin/sh env=/bin/sh" ]
  [ "${lines[1]}" = "status=0" ]
}

@test "a line with no shell metacharacter is executed by make itself, any metacharacter hands it to sh" {
  run_lab "$PROBE" fastpath "$W" "" fast
  [ "$status" -eq 0 ]
  [[ ${lines[0]} == "parent="*make ]]
  [ "${lines[1]}" = "status=0" ]

  mkdir "$W/b"
  run_lab "$PROBE" fastpath "$W/b" "" slow
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "parent=sh" ]
  [ "${lines[1]}" = "status=0" ]
}

@test "a missing command reports make's own error on the fast path and the shell's on the slow path" {
  run_lab "$PROBE" fastpath "$W" "" fast-missing
  [ "$status" -eq 0 ]
  [[ $output == *"nosuchcmd-xyz: No such file or directory"* ]]
  [[ $output != *"not found"* ]]
  [[ $output == *"status=2" ]]
  if make_apple; then
    # Measured with Apple's /usr/bin/make 3.81: make's own failed exec is reported as Error 1.
    [[ $output == *"Error 1"$'\n'"status=2" ]]
  else
    # Upstream 3.81 and 4.4.1 report the 127 the failed exec produced.
    [[ $output == *"Error 127"$'\n'"status=2" ]]
  fi

  mkdir "$W/b" "$W/c"
  run_lab "$PROBE" fastpath "$W/b" "" slow-missing
  [ "$status" -eq 0 ]
  [[ $output == *"nosuchcmd-xyz: "*"not found"* ]]
  [[ $output != *"No such file or directory"* ]]
  [[ $output == *"status=2" ]]
  # The shell itself exits 127 for a command it cannot find, under every make measured.
  [[ $output == *"Error 127"$'\n'"status=2" ]]

  # A SHELL string other than the compiled-in default turns the fast path off even for a plain line.
  run_lab "$PROBE" fastpath "$W/c" "" shell-fast-missing
  [ "$status" -eq 0 ]
  [[ $output == *"not found"* ]]
  [[ $output != *"No such file or directory"* ]]
}

@test "make expands every line of a recipe before it runs the first one" {
  run_lab "$PROBE" eager "$W"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "flag-present-before-line-2" ]
  [ "${lines[1]}" = "expanded-by-make" ]
  [ "${lines[2]}" = "status=0" ]
}

@test "a backslash-newline in a recipe line reaches the shell, which decides what it means" {
  run_lab "$PROBE" bsnl "$W" "$RSHELL"
  [ "$status" -eq 0 ]
  if make_apple; then
    # Measured with Apple's /usr/bin/make 3.81: the pair is dropped even inside single quotes.
    # Upstream GNU make 3.81 built from the release tarball keeps it, like 4.4.1.
    [ "${lines[0]}" = "ab|cd|ef|" ]
    [ "${lines[1]}" = "status=0" ]
  else
    [ "${lines[0]}" = "a\\" ]
    [ "${lines[1]}" = "b|cd|ef|" ]
    [ "${lines[2]}" = "status=0" ]
  fi
}

@test "make passes backslashes through untouched and the recipe shell decides what echo does with them" {
  run_lab "$PROBE" echo "$W" "$RSHELL"
  [ "$status" -eq 0 ]
  got=${lines[0]}
  [ "${lines[1]}" = 'a\tb' ]
  [ "${lines[2]}" = "status=0" ]
  # shellcheck disable=SC2016 # the quoted text is the shell under test's input
  run_lab_c 'echo '\''a\tb'\'
  [ "$status" -eq 0 ]
  [ "$got" = "$output" ]
}

@test "a fatal signal makes make delete the half-written target and kill the recipe process" {
  run_lab "$PROBE" sigterm "$W" "" default
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    ksh93) want=271 ;;
    yash) want=399 ;;
    bash | zsh | zsh-sh | dash | busybox | posh | mksh) want=143 ;;
    *) false ;;
  esac
  [ "${lines[0]}" = "make-wait-status=$want" ]
  [ "${lines[1]}" = "target-after=absent" ]
  [ "${lines[2]}" = "deleting-message-lines=1" ]
  [ "${lines[3]}" = "recipe-process=gone" ]
}

@test "a target named by .PRECIOUS survives the same signal" {
  run_lab "$PROBE" sigterm "$W" "" precious
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "target-after=present" ]
  [ "${lines[2]}" = "deleting-message-lines=0" ]
  [ "${lines[3]}" = "recipe-process=gone" ]
}

@test "a failed recipe leaves its target behind unless .DELETE_ON_ERROR is set" {
  run_lab "$PROBE" deleteonerror "$W" "" plain
  [ "$status" -eq 0 ]
  [[ $output == *"Error 1"* ]]
  [[ $output != *"Deleting file"* ]]
  [[ $output == *"status=2"* ]]
  [[ $output == *"target-after=present" ]]

  mkdir "$W/b"
  run_lab "$PROBE" deleteonerror "$W/b" "" delete
  [ "$status" -eq 0 ]
  [[ $output == *"Error 1"* ]]
  [[ $output == *"Deleting file"* ]]
  [[ $output == *"target-after=absent" ]]
}

@test "a recipe line is one argument to execve, so a line past the argument limit fails with E2BIG" {
  run_lab "$PROBE" argmax "$W" "" small
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "line-ran-100000" ]
  [ "${lines[1]}" = "status=0" ]
  [[ ${lines[2]} =~ ^arg_max=[0-9]+$ ]]

  mkdir "$W/b"
  run_lab "$PROBE" argmax "$W/b" "" big
  [ "$status" -eq 0 ]
  [[ $output == *"/bin/sh: Argument list too long"* ]]
  [[ $output != *"line-ran-3000000"* ]]
  [[ $output == *"status=2"* ]]
  if make_apple; then
    # Measured with Apple's /usr/bin/make 3.81: Error 1 where the other makes measured say Error 127.
    [[ $output == *"Error 1"$'\n'"status=2"$'\n'* ]]
  else
    [[ $output == *"Error 127"$'\n'"status=2"$'\n'* ]]
  fi
}

@test "the probe rejects an unknown mode" {
  run_lab "$PROBE" nosuchmode "$W"
  [ "$status" -eq 2 ]
  [[ $output == *"unknown mode: nosuchmode"* ]]
}
