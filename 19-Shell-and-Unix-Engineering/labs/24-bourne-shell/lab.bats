#!/usr/bin/env bats
# Lab for the note "Bourne Shell": the 1978 language, its status codes, and the mechanisms
# (ENOEXEC fallback, read pushback, background stdin) the V7 source implements.
# shellcheck disable=SC2016 # code strings passed to run_lab_c belong to the shell under test

setup() {
  load ../lib/lab
  LAB="$BATS_TEST_DIRNAME"
  # A seekable input of 201 lines (about 12 KB, more than any stdio-style 4 KiB block).
  IN="$BATS_TEST_TMPDIR/in"
  awk 'BEGIN { print "first"; for (i = 1; i <= 200; i++) print "line " i " ................................................" }' >"$IN"
}

@test "tel.sh prints the matches for each argument in argument order (paper section III)" {
  printf 'bert mh0789\nfred mh0123\n' >"$BATS_TEST_TMPDIR/telnos"
  export TELNOS="$BATS_TEST_TMPDIR/telnos"
  run_lab "$LAB/tel.sh" fred bert
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'fred mh0123\nbert mh0789')" ]
}

@test "v1978.sh: the 1978 language behaves identically in every shell, except posh rejects 1978 trap 0" {
  run_lab "$LAB/v1978.sh"
  [ "$status" -eq 0 ]
  expected=$(
    cat <<'EOT'
1 default: A B B
2 null versus unset: [] [set] [unset] []
3 question form: abandoned
4 no rescan: $x
4 eval: pqr
5 x: alternative
5 y: alternative
5 z: default
5 a.c: c file
6 1a
6 1b
7 loop x
7 loop xx
8 here: fred $user
8 raw: $user \$user
9 read: one|two three
10 trap: hi
10 trap: bye
10 status: 3
11 trap reset
12 env: 450
12 after: unset
13 3 a b c b
13 2 b c
14 cmd: /usr/fred/bin
14 trailing: [x]
15 readonly: protected
16 caret: x ^ y
EOT
  )
  case $(lab_shell_family) in
    # posh 0.14.1 rejects the unsigned-integer `trap 0` reset form (POSIX.1-2024 XCU trap),
    # aborting the subshell at line 71 with `trap: no signals specified` instead of `11 trap reset`.
    posh)
      before=${expected%%"11 trap reset"*}
      after=${expected#*"11 trap reset"}
      case $output in
        "${before}"*"trap: no signals specified${after}") ;;
        *) false ;;
      esac
      ;;
    bash | zsh | zsh-sh | dash | ksh93 | mksh | yash | busybox)
      [ "$output" = "$expected" ]
      ;;
    *) false ;;
  esac
}

@test "atstar.sh: \"\$@\" keeps fields, \"\$*\" joins them with the first IFS character" {
  run_lab "$LAB/atstar.sh" a "b c" ""
  [ "$status" -eq 0 ]
  expected=$(
    cat <<'EOT'
"$@" 3 args: <a> <b c> <>
"$*" 1 args: <a b c >
${1+"$@"} 3 args: <a> <b c> <>
IFS=: "$*" 1 args: <a:b c:>
EOT
  )
  [ "$output" = "$expected" ]
}

@test "atstar.sh: with no arguments \"\$@\" is zero fields and \"\$*\" is one empty field" {
  run_lab "$LAB/atstar.sh"
  [ "$status" -eq 0 ]
  expected=$(
    cat <<'EOT'
"$@" 0 args:
"$*" 1 args: <>
${1+"$@"} 0 args:
IFS=: "$*" 1 args: <>
EOT
  )
  [ "$output" = "$expected" ]
}

@test "status.sh: an exit code passes through unchanged" {
  run_lab "$LAB/status.sh" exit3
  [ "$status" -eq 0 ]
  [ "$output" = 3 ]
}

@test "status.sh: a missing command is 127 (V7 used 1)" {
  run_lab "$LAB/status.sh" notfound
  [ "$status" -eq 0 ]
  [ "$output" = 127 ]
}

@test "status.sh: a file without the execute bit is 126" {
  printf 'echo hi\n' >"$BATS_TEST_TMPDIR/nox"
  chmod 644 "$BATS_TEST_TMPDIR/nox"
  run_lab "$LAB/status.sh" notexec "$BATS_TEST_TMPDIR/nox"
  [ "$status" -eq 0 ]
  [ "$output" = 126 ]
}

@test "status.sh: death by SIGKILL is 128+9 in most shells, 256+9 in ksh93, 384+9 in yash" {
  run_lab "$LAB/status.sh" killed
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | posh | mksh) [ "$output" = 137 ] ;;
    ksh93) [ "$output" = 265 ] ;;
    yash) [ "$output" = 393 ] ;;
    *) false ;;
  esac
}

@test "status.sh: a pipeline has the status of its last command (V7 await took the first nonzero)" {
  run_lab "$LAB/status.sh" pipe
  [ "$status" -eq 0 ]
  [ "$output" = 0 ]
}

@test "ENOEXEC: an executable file with no #! line is run by a shell with its arguments" {
  printf 'echo "ran $# <$1> <$2> 0=$0"\necho "sig=${BASH_VERSION-}"\n' >"$BATS_TEST_TMPDIR/plain"
  chmod +x "$BATS_TEST_TMPDIR/plain"
  run_lab_c 'cd "$1" && ./plain a "b c"' sh "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  first=$(printf '%s\n' "$output" | sed -n 1p)
  sig=$(printf '%s\n' "$output" | sed -n 2p)
  case $first in
    "ran 2 <a> <b c> 0="*plain) ;;
    *) false ;;
  esac
  # Which interpreter runs it is the shell's choice (POSIX.1-2024 XCU 2.9.1.6).
  # bash runs it itself (bash-5.3 execute_cmd.c, shell_execve); dash re-execs the system sh
  # (dash exec.c, tryexec); the other families are not asserted because their source was not read.
  case $(lab_shell_family) in
    bash)
      version=$(lab_shell_version)
      [ "$sig" = "sig=$version" ]
      ;;
    dash)
      run /bin/sh "$BATS_TEST_TMPDIR/plain" a "b c"
      [ "$status" -eq 0 ]
      direct=$(printf '%s\n' "$output" | sed -n 2p)
      [ "$sig" = "$direct" ]
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93) ;;
    *) false ;;
  esac
}

@test "read on a seekable file leaves the rest of the file for the next command" {
  run_lab_c '{ read -r a; printf "%s\n" "$a"; cat >"$2"; } <"$1"' sh "$IN" "$BATS_TEST_TMPDIR/rest"
  [ "$status" -eq 0 ]
  [ "$output" = first ]
  n=$(grep -c '' "$BATS_TEST_TMPDIR/rest")
  [ "$n" -eq 200 ]
  head=$(sed -n 1p "$BATS_TEST_TMPDIR/rest")
  [ "${head%% .*}" = "line 1" ]
}

@test "read on a pipe leaves the rest of the stream for the next command" {
  run_lab_c 'cat "$1" | { read -r a; printf "%s\n" "$a"; cat >"$2"; }' sh "$IN" "$BATS_TEST_TMPDIR/rest"
  [ "$status" -eq 0 ]
  [ "$output" = first ]
  n=$(grep -c '' "$BATS_TEST_TMPDIR/rest")
  [ "$n" -eq 200 ]
}

@test "an asynchronous command's standard input is /dev/null (POSIX.1-2024 XCU 2.9.3.1), except in zsh" {
  # The input is redirected for the whole shell with exec, so the async list itself has no redirection.
  run_lab_c 'exec <"$1"; cat >"$2" & wait; cat >"$3"' sh "$IN" "$BATS_TEST_TMPDIR/bg" "$BATS_TEST_TMPDIR/fg"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | dash | busybox | posh | mksh | ksh93 | yash)
      # V7 and POSIX: the background cat read /dev/null, so the foreground cat gets the whole file.
      [ ! -s "$BATS_TEST_TMPDIR/bg" ]
      n=$(grep -c '' "$BATS_TEST_TMPDIR/fg")
      [ "$n" -eq 201 ]
      ;;
    zsh | zsh-sh)
      # zsh 5.9.2 keeps the shell's stdin for the background job despite its manual (measured on macOS).
      n=$(grep -c '' "$BATS_TEST_TMPDIR/bg")
      [ "$n" -eq 201 ]
      [ ! -s "$BATS_TEST_TMPDIR/fg" ]
      ;;
    *) false ;;
  esac
}
