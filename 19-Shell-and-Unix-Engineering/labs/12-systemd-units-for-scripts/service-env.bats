#!/usr/bin/env bats
# Tests for the execution environment systemd gives a script, reproduced with the sockrun helper:
# standard input is /dev/null, standard output and standard error are one AF_UNIX stream socket
# (StandardOutput=journal), and SIGPIPE is ignored (IgnoreSIGPIPE=yes). fd-probe reports the
# facts from C so they do not depend on the shell under test.

setup_file() {
  local cc=${CC:-cc}
  "$cc" -Wall -Wextra -Werror -O1 -o "$BATS_FILE_TMPDIR/sockrun" "$BATS_TEST_DIRNAME/sockrun.c"
  "$cc" -Wall -Wextra -Werror -O1 -o "$BATS_FILE_TMPDIR/fd-probe" "$BATS_TEST_DIRNAME/fd-probe.c"
}

setup() {
  load ../lib/lab
  UNDER="$BATS_TEST_DIRNAME/under.sh"
  SOCKRUN="$BATS_FILE_TMPDIR/sockrun"
  PROBE="$BATS_FILE_TMPDIR/fd-probe"
  NL='
'
}

@test "control: outside sockrun, bats gives the command a pipe on standard output" {
  run "$PROBE" type 1
  [ "$status" -eq 0 ]
  [ "$output" = "pipe" ]
}

@test "under sockrun, descriptor 0 is /dev/null and descriptors 1 and 2 are sockets" {
  run_lab "$UNDER" "$SOCKRUN" "\"$PROBE\" type 0; \"$PROBE\" type 1; \"$PROBE\" type 2"
  [ "$status" -eq 0 ]
  [ "$output" = "chr${NL}socket${NL}socket" ]
}

@test "a script that reads standard input gets end-of-file at once and has no terminal" {
  run_lab "$UNDER" "$SOCKRUN" 'read x; echo "read=$?"; if [ -t 0 ]; then echo tty; else echo notty; fi'
  [ "$status" -eq 0 ]
  [ "$output" = "read=1${NL}notty" ]
}

@test "echo to descriptor 2 works on a socket" {
  run_lab "$UNDER" "$SOCKRUN" 'echo hello >&2'
  [ "$status" -eq 0 ]
  [ "$output" = "hello" ]
}

@test "opening /dev/stderr for writing fails with ENXIO where it is a link to /proc/self/fd, and succeeds where it dups the descriptor" {
  run_lab "$UNDER" "$SOCKRUN" "\"$PROBE\" open /dev/stderr"
  [ "$status" -eq 0 ]
  if [ -d /proc/self/fd ]; then
    # Linux: open(2) lists ENXIO for a UNIX domain socket; fs/inode.c gives socket inodes no_open_fops.
    [ "$output" = "ENXIO" ]
  else
    # macOS (measured here): /dev/stderr is /dev/fd/2, and opening it duplicates descriptor 2.
    [ "$output" = "ok" ]
  fi
}

@test "echo text > /dev/stderr loses its text on a socket where /dev/stderr cannot be opened" {
  run_lab "$UNDER" "$SOCKRUN" 'echo lost > /dev/stderr; echo "rc=$?"'
  [ "$status" -eq 0 ]
  if [ -d /proc/self/fd ]; then
    case $(lab_shell_family) in
      ksh93)
        # ksh93 may open /dev/stderr itself instead of through the kernel; the result is recorded, not guessed.
        [ -n "$output" ]
        ;;
      bash | dash | zsh | zsh-sh | busybox | mksh | posh | yash)
        case $output in
          *lost*) false ;;
          *) ;;
        esac
        case $output in
          *"rc=0") false ;;
          *rc=*) ;;
          *) false ;;
        esac
        ;;
      *) false ;;
    esac
  else
    [ "$output" = "lost${NL}rc=0" ]
  fi
}

@test "SIGPIPE is ignored for the service and the shell passes the disposition on" {
  run "$PROBE" sigpipe
  [ "$status" -eq 0 ]
  [ "$output" = "default" ]
  run_lab "$UNDER" "$SOCKRUN" "\"$PROBE\" sigpipe"
  [ "$status" -eq 0 ]
  [ "$output" = "ignored" ]
}

@test "sockrun passes the command's exit status through" {
  run_lab "$UNDER" "$SOCKRUN" 'exit 7'
  [ "$status" -eq 7 ]
}
