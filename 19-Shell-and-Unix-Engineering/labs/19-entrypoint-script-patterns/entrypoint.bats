#!/usr/bin/env bats
# Tests for the entrypoint patterns: argv dispatch, secrets from files, first-start init,
# exec versus a child process, signal delivery, and the exec "$@" hazards.
# shellcheck disable=SC2016,SC2030,SC2031 # code strings belong to the shell under test; variables are exported per test on purpose

setup() {
  load ../lib/lab
  LAB_DIR=$BATS_TEST_DIRNAME
  export LAB_SHELL="${LAB_SHELL:-sh}"
  export DRIVE_TMP=$BATS_TEST_TMPDIR
  export ENTRY_DEFAULT_CMD="$LAB_DIR/app.sh"
  unset APP_USER APP_PASSWORD APP_USER_FILE APP_PASSWORD_FILE ENTRY_INIT_DIR ENTRY_STATE_DIR
}

# field NAME: set F to the value of NAME=value in the one-line report held in $output.
field() {
  local rest=${output#*"$1"=}
  F=${rest%% *}
}

# ---- argv dispatch ----

@test "an empty argv runs the default command with no arguments" {
  run_lab "$LAB_DIR/entrypoint.sh"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "app: 0 args:" ]
}

@test "a leading dash hands every argument to the default command" {
  run_lab "$LAB_DIR/entrypoint.sh" -v --flag 'x y'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "app: 3 args: <-v> <--flag> <x y>" ]
}

@test "an explicit command replaces the default and keeps empty and spaced arguments" {
  run_lab "$LAB_DIR/entrypoint.sh" "$LAB_DIR/app.sh" a 'b c' ''
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "app: 3 args: <a> <b c> <>" ]
  run_lab "$LAB_DIR/entrypoint.sh" /bin/echo hi
  [ "$status" -eq 0 ]
  [ "$output" = hi ]
}

@test "a missing default command is a usage error, not a silent success" {
  unset ENTRY_DEFAULT_CMD
  run_lab "$LAB_DIR/entrypoint.sh"
  [ "$status" -eq 64 ]
  case $output in
    *"ENTRY_DEFAULT_CMD is not set"*) ;;
    *) false ;;
  esac
}

# ---- secrets from files ----

@test "VAR_FILE fills VAR, strips every trailing newline, and is removed from the environment" {
  printf 's3cret-EXAMPLE\n\n' >"$BATS_TEST_TMPDIR/pw"
  export APP_PASSWORD_FILE="$BATS_TEST_TMPDIR/pw"
  run_lab "$LAB_DIR/entrypoint.sh"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'password-length: 14'
  printf '%s\n' "$output" | grep -qx 'password-file-var: unset'
}

@test "setting both VAR and VAR_FILE is refused with status 64" {
  printf 'x\n' >"$BATS_TEST_TMPDIR/pw"
  export APP_PASSWORD=inline APP_PASSWORD_FILE="$BATS_TEST_TMPDIR/pw"
  run_lab "$LAB_DIR/entrypoint.sh"
  [ "$status" -eq 64 ]
  case $output in
    *"both APP_PASSWORD and APP_PASSWORD_FILE are set"*) ;;
    *) false ;;
  esac
}

@test "a VAR_FILE that is not readable is refused with status 64" {
  export APP_PASSWORD_FILE="$BATS_TEST_TMPDIR/missing"
  run_lab "$LAB_DIR/entrypoint.sh"
  [ "$status" -eq 64 ]
  case $output in
    *"APP_PASSWORD_FILE is not a readable file"*) ;;
    *) false ;;
  esac
}

@test "the default applies when neither VAR nor VAR_FILE is set, and a set value wins" {
  run_lab "$LAB_DIR/entrypoint.sh"
  printf '%s\n' "$output" | grep -qx 'user: app'
  export APP_USER=bob
  run_lab "$LAB_DIR/entrypoint.sh"
  printf '%s\n' "$output" | grep -qx 'user: bob'
}

# ---- first-start initialization ----

make_init_dir() {
  mkdir -p "$BATS_TEST_TMPDIR/init.d" "$BATS_TEST_TMPDIR/state"
  printf '%s\n' '#!/bin/sh' 'echo run >>"$ENTRY_STATE_DIR/log"' 'FROM_EXEC=1; export FROM_EXEC' \
    >"$BATS_TEST_TMPDIR/init.d/10-run.sh"
  chmod +x "$BATS_TEST_TMPDIR/init.d/10-run.sh"
  printf '%s\n' 'echo source >>"$ENTRY_STATE_DIR/log"' 'FROM_SOURCE=1; export FROM_SOURCE' \
    >"$BATS_TEST_TMPDIR/init.d/20-source.sh"
  printf 'not a script\n' >"$BATS_TEST_TMPDIR/init.d/30-notes.txt"
  export ENTRY_INIT_DIR="$BATS_TEST_TMPDIR/init.d" ENTRY_STATE_DIR="$BATS_TEST_TMPDIR/state"
}

@test "init files run once: executable ones run, others are sourced, the rest ignored" {
  make_init_dir
  run_lab "$LAB_DIR/entrypoint.sh"
  [ "$status" -eq 0 ]
  # An executed file cannot export into the entrypoint; a sourced one can.
  printf '%s\n' "$output" | grep -qx 'init-exec: unset'
  printf '%s\n' "$output" | grep -qx 'init-source: 1'
  case $output in
    *"ignoring $BATS_TEST_TMPDIR/init.d/30-notes.txt"*) ;;
    *) false ;;
  esac
  log=$(cat "$BATS_TEST_TMPDIR/state/log")
  [ "$log" = "run
source" ]
  [ -e "$BATS_TEST_TMPDIR/state/initialized" ]
  # A second start skips init, so the sourced export is gone: the app must not depend on it.
  run_lab "$LAB_DIR/entrypoint.sh"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'init-source: unset'
  log=$(cat "$BATS_TEST_TMPDIR/state/log")
  [ "$log" = "run
source" ]
}

@test "a failing init file stops the start with its status and leaves no marker" {
  make_init_dir
  printf '%s\n' '#!/bin/sh' 'exit 3' >"$BATS_TEST_TMPDIR/init.d/15-fail.sh"
  chmod +x "$BATS_TEST_TMPDIR/init.d/15-fail.sh"
  run_lab "$LAB_DIR/entrypoint.sh"
  [ "$status" -eq 3 ]
  [ ! -e "$BATS_TEST_TMPDIR/state/initialized" ]
  case $output in
    *"app:"*) false ;;
    *) : ;;
  esac
}

@test "an init directory without a state directory is refused with status 64" {
  export ENTRY_INIT_DIR="$BATS_TEST_TMPDIR"
  run_lab "$LAB_DIR/entrypoint.sh"
  [ "$status" -eq 64 ]
}

# ---- exec versus a child process ----

@test "exec makes the app the very process the shell started" {
  run_lab "$LAB_DIR/drive.sh" pid "$LAB_DIR/entrypoint.sh" "$LAB_DIR/app.sh" a
  [ "$status" -eq 0 ]
  field spawned
  spawned=$F
  [ -n "$spawned" ]
  field app
  [ "$F" = "$spawned" ]
  field status
  [ "$F" = 0 ]
}

@test "a wrapper that does not exec is the parent of the app, a different process" {
  run_lab "$LAB_DIR/drive.sh" pid "$LAB_DIR/supervise.sh" "$LAB_DIR/app.sh" a
  [ "$status" -eq 0 ]
  field spawned
  spawned=$F
  field app
  app=$F
  [ -n "$spawned" ]
  [ -n "$app" ]
  [ "$app" != "$spawned" ]
  field status
  [ "$F" = 0 ]
}

# ---- signals ----

@test "a signal sent to an exec'd entrypoint is delivered to the app itself" {
  run_lab "$LAB_DIR/drive.sh" signal "$LAB_DIR/entrypoint.sh" "$LAB_DIR/child.sh"
  [ "$status" -eq 0 ]
  field wrapper
  first=$F
  field child
  [ "$first" = "$F" ]
  field term-seen
  [ "$F" = yes ]
  field status
  [ "$F" = 42 ]
  field child-alive
  [ "$F" = no ]
}

@test "a supervisor forwards TERM to its child and exits with the child's status" {
  run_lab "$LAB_DIR/drive.sh" signal "$LAB_DIR/supervise.sh" "$LAB_DIR/child.sh"
  [ "$status" -eq 0 ]
  field wrapper
  first=$F
  field child
  [ "$first" != "$F" ]
  field term-seen
  [ "$F" = yes ]
  field status
  [ "$F" = 42 ]
  field child-alive
  [ "$F" = no ]
}

@test "a wrapper with no exec and no trap never forwards TERM, and the child runs undisturbed" {
  run_lab "$LAB_DIR/drive.sh" signal "$LAB_DIR/naive-wrapper.sh" "$LAB_DIR/child.sh"
  [ "$status" -eq 0 ]
  field term-seen
  [ "$F" = no ]
  field child-alive
  case $(lab_shell_family) in
    # posh and mksh catch SIGTERM internally and wait in j_waitj until the foreground child exits
    # on its own before dying or exiting 143, so child.sh has already finished when wait returns.
    posh | mksh) [ "$F" = no ] ;;
    bash | dash | ksh93 | zsh | zsh-sh | yash | busybox) [ "$F" = yes ] ;;
    *) false ;;
  esac
  # POSIX.1-2024 XCU 2.8.2: death by a signal is an exit status above 128.
  field status
  [ "$F" -gt 128 ]
}

@test "a supervisor passes the child's plain exit status through" {
  run_lab "$LAB_DIR/supervise.sh" /bin/sh -c 'exit 7'
  [ "$status" -eq 7 ]
}

@test "an asynchronous job gets /dev/null as stdin unless stdin was saved first" {
  printf 'hi' >"$BATS_TEST_TMPDIR/in.txt"
  # The fd3 form preserves stdin in every shell.
  run_lab "$LAB_DIR/bg-stdin.sh" fd3 <"$BATS_TEST_TMPDIR/in.txt"
  [ "$status" -eq 0 ]
  [ "$output" = hi ]
  # Plain "cmd &": POSIX.1-2024 XCU 2.9.3.1 requires /dev/null; native zsh keeps stdin.
  run_lab "$LAB_DIR/bg-stdin.sh" plain <"$BATS_TEST_TMPDIR/in.txt"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh | zsh-sh) [ "$output" = hi ] ;;
    bash | dash | ksh93 | busybox | mksh | yash | posh) [ -z "$output" ] ;;
    *) false ;;
  esac
  # "cmd <&0 &" is not portable: bash and zsh keep stdin; the others duplicate the /dev/null
  # that descriptor 0 already holds.
  run_lab "$LAB_DIR/bg-stdin.sh" dup <"$BATS_TEST_TMPDIR/in.txt"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh) [ "$output" = hi ] ;;
    dash | ksh93 | busybox | mksh | yash | posh) [ -z "$output" ] ;;
    *) false ;;
  esac
}

# ---- exec "$@" hazards ----

@test "exec with no operands does nothing, so an empty argv falls through" {
  run_lab_c 'exec "$@"; echo survived' sh
  [ "$status" -eq 0 ]
  [ "$output" = survived ]
}

@test "an assignment word is not a command, so exec reports not found (127)" {
  run_lab_c 'exec "$@"' sh FOO=bar "$LAB_DIR/app.sh"
  [ "$status" -eq 127 ]
}

@test "exec skips shell functions, except in native zsh, mksh, and posh" {
  run_lab_c 'f() { echo func; }; exec f'
  case $(lab_shell_family) in
    zsh | mksh | posh)
      [ "$status" -eq 0 ]
      [ "$output" = func ]
      ;;
    bash | dash | ksh93 | busybox | yash | zsh-sh) [ "$status" -eq 127 ] ;;
    *) false ;;
  esac
}

@test "a leading dash word is an exec option in some shells and a command name in others" {
  # Control: without the dash word, exec passes the exported variable on.
  run_lab_c 'FOO=1; export FOO; exec "$@"' sh /usr/bin/env
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'FOO=1'
  run_lab_c 'FOO=1; export FOO; exec "$@"' sh -c /usr/bin/env
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | ksh93 | mksh | yash)
      # -c is an option here: the environment is cleared, so FOO is gone.
      [ "$status" -eq 0 ]
      if printf '%s\n' "$output" | grep -qx 'FOO=1'; then false; fi
      ;;
    busybox) [ "$status" -eq 2 ] ;; # ash parses options and rejects -c ("illegal option")
    dash | posh) [ "$status" -eq 127 ] ;;
    *) false ;;
  esac
}

@test "a script whose shebang ends in a carriage return fails loudly" {
  printf '#!/bin/sh\r\necho hi\n' >"$BATS_TEST_TMPDIR/crlf.sh"
  chmod +x "$BATS_TEST_TMPDIR/crlf.sh"
  run_lab_c 'exec "$@"' sh "$BATS_TEST_TMPDIR/crlf.sh"
  [ -n "$output" ]
  case $output in
    hi) false ;;
    *) : ;;
  esac
  case $(lab_shell_family) in
    bash)
      # 3.2: 1; 5.2.37 on Linux: 127 "required file not found"; 5.3 on macOS: 126 "bad interpreter".
      case $(lab_shell_version) in
        3.2*) [ "$status" -ne 0 ] ;;
        *) [ "$status" -eq 126 ] || [ "$status" -eq 127 ] ;;
      esac
      ;;
    dash | busybox | ksh93 | zsh | zsh-sh | yash) [ "$status" -eq 127 ] ;;
    mksh) [ "$status" -eq 126 ] ;;
    posh) [ "$status" -eq 1 ] ;;
    *) false ;;
  esac
}

@test "a script with no shebang is run by the shell itself (POSIX.1-2024 XCU 2.9.1.6)" {
  printf 'echo noshebang\n' >"$BATS_TEST_TMPDIR/nosb.sh"
  chmod +x "$BATS_TEST_TMPDIR/nosb.sh"
  run_lab_c 'exec "$@"' sh "$BATS_TEST_TMPDIR/nosb.sh"
  [ "$status" -eq 0 ]
  [ "$output" = noshebang ]
}

@test "a missing path is 127 and a file without the execute bit is 126" {
  run_lab_c 'exec "$@"' sh "$BATS_TEST_TMPDIR/nothere"
  case $(lab_shell_family) in
    bash)
      case $(lab_shell_version) in
        3.2*) [ "$status" -eq 126 ] ;; # bash 3.2 reports 126 for a missing path
        *) [ "$status" -eq 127 ] ;;
      esac
      ;;
    dash | busybox | ksh93 | zsh | zsh-sh | mksh | yash | posh) [ "$status" -eq 127 ] ;;
    *) false ;;
  esac
  : >"$BATS_TEST_TMPDIR/noexec"
  chmod 644 "$BATS_TEST_TMPDIR/noexec"
  run_lab_c 'exec "$@"' sh "$BATS_TEST_TMPDIR/noexec"
  [ "$status" -eq 126 ]
}

# ---- shell facts the init loop relies on ----

@test "sourcing from a pipeline stage is lost where the last stage is a subshell" {
  run_lab "$LAB_DIR/pipe-source.sh" redirect
  [ "$status" -eq 0 ]
  [ "$output" = "X=sourced" ]
  run_lab "$LAB_DIR/pipe-source.sh" pipe
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | dash | busybox | mksh | yash | posh | zsh-sh) [ "$output" = "X=orig" ] ;;
    ksh93 | zsh) [ "$output" = "X=sourced" ] ;;
    *) false ;;
  esac
}

@test "an unmatched glob stays literal, except in native zsh where it is an error" {
  mkdir "$BATS_TEST_TMPDIR/empty"
  run_lab_c 'cd "$1" && for f in ./nomatch-*; do echo "[$f]"; done' sh "$BATS_TEST_TMPDIR/empty"
  case $(lab_shell_family) in
    zsh) [ "$status" -ne 0 ] ;;
    bash | dash | ksh93 | busybox | mksh | yash | posh | zsh-sh)
      [ "$status" -eq 0 ]
      [ "$output" = "[./nomatch-*]" ]
      ;;
    *) false ;;
  esac
}
