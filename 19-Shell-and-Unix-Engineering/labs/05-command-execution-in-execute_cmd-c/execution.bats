#!/usr/bin/env bats
# How a shell executes commands: lookup order, status ladder, pipelines, assignments, redirections.
# shellcheck disable=SC2016 # every quoted string passed to run_lab_c is code for the shell under test

setup_file() {
  "${CC:-cc}" -O2 -Wall -Wextra -Werror -D_FORTIFY_SOURCE=2 \
    -o "$BATS_FILE_TMPDIR/probe" "$BATS_TEST_DIRNAME/probe.c"
}

setup() {
  load ../lib/lab
  WALK="$BATS_TEST_DIRNAME/walk.sh"
  ASYNC="$BATS_TEST_DIRNAME/async.sh"
  PROBE="$BATS_FILE_TMPDIR/probe"
  FAMILY=$(lab_shell_family)
}

# bash_posix: succeed when the shell under test is bash in POSIX mode (macOS /bin/sh is bash 3.2 started as sh).
bash_posix() {
  [ "$FAMILY" = bash ] || return 1
  run_lab_c '[ -o posix ]'
  [ "$status" -eq 0 ]
}

# walk: run the walk script in this test's scratch directory; the lines land in $lines.
walk() {
  run_lab "$WALK" "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
}

# val KEY: print the text after "KEY: " on the matching output line.
val() {
  local l
  for l in "${lines[@]}"; do
    case $l in
      "$1: "*)
        printf '%s\n' "${l#"$1: "}"
        return 0
        ;;
      *) ;;
    esac
  done
  return 1
}

# expect KEY VALUE: the walk line KEY must equal VALUE exactly.
expect() {
  local got
  got=$(val "$1") || return 1
  [ "$got" = "$2" ]
}

# last_is TEXT: the last line of the captured output must equal TEXT exactly.
last_is() {
  [ "${lines[${#lines[@]} - 1]}" = "$1" ]
}

@test "a function wins over a PATH command and command bypasses it" {
  walk
  expect "order function-over-path" FUNC
  expect "order command-bypass" PATH
  expect "order path-after-unset" PATH
}

@test "not found is 127, not executable is 126, and a directory is 126" {
  walk
  expect "status not-found" 127
  expect "status not-executable" 126
  expect "status directory" 126
}

@test "an unusable #! interpreter is 126 in bash (127 in bash 5.2) and mksh, 1 in posh, and 127 elsewhere" {
  walk
  case $FAMILY in
    bash)
      # bash 5.2 checks ENOENT before the #! sample and exits 127; 5.3 restored the 126 path
      # (bash-5.3 CHANGES, 5.2-release to 5.3-alpha, item i); 5.2.37 measured on Debian 13 and Alpine 3.22.
      case $(lab_shell_version) in
        5.2.*) expect "status bad-interpreter" 127 ;;
        *) expect "status bad-interpreter" 126 ;;
      esac
      ;;
    zsh | zsh-sh | dash | ksh93 | yash | busybox) expect "status bad-interpreter" 127 ;;
    # mksh R59 reports any execve failure other than ENOENT on the search as 126 (measured in both images).
    mksh) expect "status bad-interpreter" 126 ;;
    # posh 0.14.1 maps every execve failure except EACCES to 1 once the file was found (measured).
    posh) expect "status bad-interpreter" 1 ;;
    *) false ;;
  esac
}

@test "a function named like a special builtin shadows it in default bash, zsh and BusyBox, loses to it in POSIX shells, or is rejected" {
  if bash_posix; then posix=yes; else posix=no; fi
  version=$(lab_shell_version)
  run_lab_c 'eval() { echo FUNC; }; eval x; echo "st=$?"'
  case $FAMILY in
    bash)
      case $posix,$version in
        no,*) [ "$output" = "$(printf 'FUNC\nst=0')" ] ;;
        # POSIX mode in bash 3.2 accepts the definition but finds the special builtin first, so eval runs "x".
        yes,3.*)
          [ "$status" -eq 0 ]
          last_is "st=127"
          case $output in
            *FUNC*) false ;;
            *) ;;
          esac
          ;;
        # bash 4.4 and later reject the definition in POSIX mode and the non-interactive shell exits.
        yes,*)
          [ "$status" -eq 2 ]
          case $output in
            *"\`eval': is a special builtin"*) ;;
            *) false ;;
          esac
          ;;
        *) false ;;
      esac
      ;;
    zsh | zsh-sh | busybox) [ "$output" = "$(printf 'FUNC\nst=0')" ] ;;
    # measured in the matrix: the definition is accepted, but lookup finds the special builtin before the function
    mksh | yash | posh)
      [ "$status" -eq 0 ]
      last_is "st=127"
      case $output in
        *FUNC*) false ;;
        *) ;;
      esac
      ;;
    dash)
      [ "$status" -ne 0 ]
      case $output in
        *"Bad function name"*) ;;
        *) false ;;
      esac
      ;;
    ksh93)
      [ "$status" -ne 0 ]
      case $output in
        *"invalid function name"*) ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "a command made only of a substitution takes the substitution's status" {
  walk
  expect "status comsub-only" 5
  case $FAMILY in
    zsh | zsh-sh) expect "status comsub-with-redirect" 0 ;;
    bash | dash | ksh93 | mksh | yash | posh | busybox) expect "status comsub-with-redirect" 6 ;;
    *) false ;;
  esac
}

@test "a pipeline takes the last status and pipefail takes the rightmost failure" {
  run_lab_c 'set -o pipefail'
  has_pipefail=$status
  walk
  expect "pipeline status" "0 1"
  if [ "$has_pipefail" -eq 0 ]; then
    expect "pipeline pipefail" 1
  else
    expect "pipeline pipefail" unsupported
  fi
}

@test "only ksh93 and native zsh run the last pipeline element in the current shell" {
  walk
  case $FAMILY in
    ksh93 | zsh) expect "pipeline last-in-current-shell" yes ;;
    bash | zsh-sh | dash | mksh | yash | posh | busybox) expect "pipeline last-in-current-shell" no ;;
    *) false ;;
  esac
}

@test "an assignment before a special builtin persists except in default bash and native zsh" {
  if bash_posix; then posix=yes; else posix=no; fi
  walk
  case $FAMILY in
    bash)
      if [ "$posix" = yes ]; then
        expect "assignment special-builtin-persists" yes
      else
        expect "assignment special-builtin-persists" no
      fi
      # POSIX mode switches the persistence on (bash-5.3 execute_cmd.c, execute_simple_command).
      run_lab_c 'set -o posix; X=1 :; echo "${X-unset}"'
      [ "$status" -eq 0 ]
      [ "$output" = 1 ]
      ;;
    zsh) expect "assignment special-builtin-persists" no ;;
    zsh-sh | dash | ksh93 | mksh | yash | posh | busybox) expect "assignment special-builtin-persists" yes ;;
    *) false ;;
  esac
}

@test "an assignment before a function call is visible inside it and persists per shell" {
  if bash_posix; then posix=yes; else posix=no; fi
  version=$(lab_shell_version)
  walk
  expect "assignment function-sees" 1
  case $FAMILY in
    bash)
      # measured: bash 3.2 and 4.4 keep it in POSIX mode, bash 5.1, 5.2 and 5.3 do not; default mode never does.
      case $posix,$version in
        yes,3.* | yes,4.*) expect "assignment function-persists" yes ;;
        *) expect "assignment function-persists" no ;;
      esac
      ;;
    zsh | dash) expect "assignment function-persists" no ;;
    zsh-sh | ksh93) expect "assignment function-persists" yes ;;
    # POSIX XCU 2.9.1.2 leaves persistence after a function unspecified; either answer conforms.
    mksh | yash | posh | busybox)
      got=$(val "assignment function-persists")
      case $got in
        yes | no) ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "a redirection error on a special builtin ends a POSIX shell but not default bash, default yash, or native zsh" {
  if bash_posix; then posix=yes; else posix=no; fi
  if [ "$FAMILY" = yash ]; then
    # yash applies the POSIX rule only with posixlycorrect on (measured: 2.58.1 continues by default,
    # exits 2 under -o posix).
    run_lab_c '[ -o posixlycorrect ]'
    if [ "$status" -eq 0 ]; then posix=yes; fi
  fi
  walk
  case $FAMILY,$posix in
    bash,yes | yash,yes) expect "redirect special-builtin-error-continues" no ;;
    bash,no | yash,no | zsh,*) expect "redirect special-builtin-error-continues" yes ;;
    zsh-sh,* | dash,* | ksh93,* | mksh,* | posh,* | busybox,*) expect "redirect special-builtin-error-continues" no ;;
    *) false ;;
  esac
  # A regular builtin never ends the shell, in any family (POSIX XCU 2.8.1).
  expect "redirect regular-builtin-error-continues" yes
}

@test "set -e is ignored in if and OR contexts even inside a function, and stops a plain call" {
  walk
  expect "errexit if-context" "[reached]"
  expect "errexit or-context" "[reached]"
  expect "errexit plain-context" "[]"
}

@test "for expands its word list once and loop statuses follow POSIX" {
  walk
  expect "loop for-expands-once" abc
  expect "loop never-ran-status" 0
  expect "loop body-status" 3
}

@test "the child gets the typed command name as argv[0] and the temporary assignment" {
  run_lab_c 'PATH=$1:$PATH X=1 probe a b; echo "after:${X-unset}"' x "$BATS_FILE_TMPDIR"
  [ "$status" -eq 0 ]
  case ${lines[0]} in
    "argv0=probe argc=3 X=1 "*) ;;
    *) false ;;
  esac
  [ "${lines[1]}" = "after:unset" ]
}

@test "a foreground child keeps its piped stdin and default INT and QUIT" {
  run_lab_c 'printf data | "$1"' x "$PROBE"
  [ "$status" -eq 0 ]
  [ "$output" = "argv0=$PROBE argc=1 X=- stdin=other sigint=dfl sigquit=dfl" ]
}

@test "an asynchronous child without job control gets /dev/null on stdin and ignored INT and QUIT" {
  lab_shell_words
  run_lab_c 'printf data | "$@"' x "${LAB_SHELL_WORDS[@]}" "$ASYNC" "$PROBE"
  [ "$status" -eq 0 ]
  case $FAMILY in
    # measured: native zsh and zsh --emulate sh leave the inherited stdin in place
    zsh | zsh-sh) stdin=other ;;
    bash | dash | ksh93 | mksh | yash | posh | busybox) stdin=devnull ;;
    *) false ;;
  esac
  case $FAMILY in
    posh) sig=dfl ;;
    mksh)
      case $(lab_shell_version) in
        *2020/10/31*) sig=dfl ;;
        *) sig=ign ;;
      esac
      ;;
    bash | zsh | zsh-sh | dash | ksh93 | yash | busybox) sig=ign ;;
    *) false ;;
  esac
  [ "$output" = "argv0=$PROBE argc=1 X=- stdin=$stdin sigint=$sig sigquit=$sig" ]
}

@test "a child killed by SIGTERM reports 128+15 except in ksh93 and yash" {
  run_lab_c '{ /bin/sh -c "kill -TERM \$\$"; } 2>/dev/null; echo "st=$?"'
  [ "$status" -eq 0 ]
  case $FAMILY in
    ksh93) last_is "st=271" ;;
    yash) last_is "st=399" ;;
    bash | zsh | zsh-sh | dash | mksh | posh | busybox) last_is "st=143" ;;
    *) false ;;
  esac
}

@test "command_not_found_handle is a bash 4 feature that BusyBox ash imitates without its status" {
  run_lab_c 'command_not_found_handle() { echo "HANDLE:$1"; return 99; }; { nosuchcmd_zzz a; } 2>/dev/null; echo "st=$?"'
  [ "$status" -eq 0 ]
  case $FAMILY in
    bash)
      case $(lab_shell_version) in
        3.*) [ "$output" = "st=127" ] ;;
        *) [ "$output" = "$(printf 'HANDLE:nosuchcmd_zzz\nst=99')" ] ;;
      esac
      ;;
    # ksh93u+ 2012 and zsh measured as 127; ksh93u+m is not measured, so accept either of its two answers.
    ksh93)
      case $output in
        "st=127" | "HANDLE:nosuchcmd_zzz"*"st=99") ;;
        *) false ;;
      esac
      ;;
    # BusyBox ash (ASH_BASH_NOT_FOUND_HOOK) calls the handler with the command name only and then forces 127.
    busybox)
      [ "$output" = "$(printf 'HANDLE:nosuchcmd_zzz\nst=127')" ]
      run_lab_c 'command_not_found_handle() { echo "argc=$#"; }; nosuchcmd_zzz a b'
      [ "$output" = "argc=1" ]
      ;;
    zsh | zsh-sh | dash | mksh | yash | posh) [ "$output" = "st=127" ] ;;
    *) false ;;
  esac
}

@test "shopt -s lastpipe runs the last pipeline element in the shell itself in bash 4.2 and later" {
  run_lab_c 'shopt -s lastpipe 2>/dev/null || echo noshopt; echo x | read -r v; echo "v=${v-unset}"'
  [ "$status" -eq 0 ]
  case $FAMILY in
    bash)
      case $(lab_shell_version) in
        3.* | 4.[01]*) [ "$output" = "$(printf 'noshopt\nv=unset')" ] ;;
        *) [ "$output" = "v=x" ] ;;
      esac
      run_lab_c 'shopt -s lastpipe; echo "main=$BASHPID"; echo a | echo "last=$BASHPID"; { echo "mid=$BASHPID"; } | { cat; }'
      [ "$status" -eq 0 ]
      case $(lab_shell_version) in
        3.* | 4.[01]*) ;;
        *)
          main=${lines[0]#main=}
          [ "${lines[1]}" = "last=$main" ]
          [ "${lines[2]}" != "mid=$main" ]
          ;;
      esac
      ;;
    ksh93 | zsh) [ "$output" = "$(printf 'noshopt\nv=x')" ] ;;
    zsh-sh | dash | mksh | yash | posh | busybox) [ "$output" = "$(printf 'noshopt\nv=unset')" ] ;;
    *) false ;;
  esac
}

@test "a file with no #! line runs as a shell script, in bash itself, and an empty one succeeds" {
  printf '%s\n' 'echo ran:${BASH_VERSION:+bash}' >"$BATS_TEST_TMPDIR/noshebang"
  : >"$BATS_TEST_TMPDIR/empty"
  chmod +x "$BATS_TEST_TMPDIR/noshebang" "$BATS_TEST_TMPDIR/empty"
  run_lab_c '"$1"; echo "st=$?"; "$2"; echo "st=$?"' x "$BATS_TEST_TMPDIR/noshebang" "$BATS_TEST_TMPDIR/empty"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "st=0" ]
  [ "${lines[2]}" = "st=0" ]
  case $FAMILY in
    bash) [ "${lines[0]}" = "ran:bash" ] ;;
    # the fallback interpreter is the shell's own choice (dash and zsh re-exec /bin/sh), so only "it ran" is portable
    zsh | zsh-sh | dash | ksh93 | mksh | yash | posh | busybox)
      case ${lines[0]} in
        ran:*) ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "a binary file with the execute bit never runs and bash and zsh say 126" {
  printf '\000\001\002\003 binary\n' >"$BATS_TEST_TMPDIR/binary"
  chmod +x "$BATS_TEST_TMPDIR/binary"
  run_lab_c '{ "$1"; } 2>/dev/null; echo "st=$?"' x "$BATS_TEST_TMPDIR/binary"
  [ "$status" -eq 0 ]
  case $FAMILY in
    bash | zsh | zsh-sh) [ "$output" = "st=126" ] ;;
    # the fallback runs /bin/sh on the file, so the status depends on that shell; it is never success
    dash | ksh93 | mksh | yash | posh | busybox) [ "$output" != "st=0" ] ;;
    *) false ;;
  esac
}

@test "bash names a CRLF interpreter with ^M in its bad interpreter message, mksh returns 126, posh 1, others 127" {
  printf '#!/bin/sh\r\necho hi\r\n' >"$BATS_TEST_TMPDIR/crlf"
  chmod +x "$BATS_TEST_TMPDIR/crlf"
  run_lab_c '"$1"; echo "st=$?"' x "$BATS_TEST_TMPDIR/crlf"
  [ "$status" -eq 0 ]
  case $FAMILY in
    bash)
      case $(lab_shell_version) in
        5.2.*)
          case $output in
            *"cannot execute: required file not found"*"st=127") ;;
            *) false ;;
          esac
          ;;
        *)
          case $output in
            *"/bin/sh^M: bad interpreter"*"st=126") ;;
            *) false ;;
          esac
          ;;
      esac
      ;;
    zsh | zsh-sh | dash | ksh93 | yash | busybox) last_is "st=127" ;;
    mksh) last_is "st=126" ;;
    posh) last_is "st=1" ;;
    *) false ;;
  esac
}

@test "an argument of 2000000 bytes makes execve fail with E2BIG and the shell reports 126 (zsh 127, posh 1)" {
  # one 2000000-byte string exceeds MAX_ARG_STRLEN (32 pages) on Linux and ARG_MAX on macOS
  run_lab_c 'x=$(head -c 2000000 /dev/zero | tr "\000" a); { /bin/echo "$x" >/dev/null; } 2>&1; echo "st=$?"'
  [ "$status" -eq 0 ]
  case $FAMILY in
    zsh | zsh-sh) last_is "st=127" ;;
    bash | dash | ksh93 | mksh | yash | busybox) last_is "st=126" ;;
    posh) last_is "st=1" ;;
    *) false ;;
  esac
  case $output in
    *"too long"*) ;;
    *) false ;;
  esac
}
