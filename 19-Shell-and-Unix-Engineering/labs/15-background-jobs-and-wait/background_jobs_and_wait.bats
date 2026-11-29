#!/usr/bin/env bats
# Lab for the note "Background Jobs and wait": what `&` hands to the child, what `wait` reports,
# and where shells disagree. Every probe is computed by a script under the shell under test.

setup() {
  load ../lib/lab
  LAB=$BATS_TEST_DIRNAME
  VICTIM=$BATS_TEST_TMPDIR/bgvictim
  # ksh93 can spill command substitution output to a temporary file.
  export TMPDIR="$BATS_TEST_TMPDIR"
  "${CC:-cc}" -Wall -Wextra -Werror -o "$VICTIM" "$LAB/bgvictim.c"
  [ -x "$VICTIM" ]
  export VICTIM
  printf 'input\n' >"$BATS_TEST_TMPDIR/in.txt"
}

# val KEY: the value of the `KEY=value` line in $output.
val() {
  printf '%s\n' "$output" | sed -n "s/^$1=//p"
}

# line LABEL: the text after `LABEL: ` in $output.
line() {
  printf '%s\n' "$output" | sed -n "s/^$1: //p"
}

# is_bash_posix: print yes when the shell under test is bash in POSIX mode, no otherwise.
is_bash_posix() {
  run_lab_c 'if [ -o posix ]; then echo yes; else echo no; fi'
  [ "$status" -eq 0 ] || return 1
  printf '%s\n' "$output"
}

probe_wait() {
  run_lab "$LAB/wait_probe.sh" "$1" "$VICTIM" "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
}

probe_async() {
  run_lab "$LAB/async_state.sh" "$1" "$BATS_TEST_TMPDIR" "$VICTIM" "$BATS_TEST_TMPDIR/in.txt"
  [ "$status" -eq 0 ]
}

@test "wait PID returns that child's exit status, and the async list itself reports 0" {
  probe_wait status
  [ "$(val wait_pid)" = 7 ]
  [ "$(val wait_all)" = 0 ]
  [ "$(val async_list)" = 0 ]
  [ "$(val last_operand)" = 3 ]
  [ "$(val not_a_child)" = 127 ]
}

@test "wait with several operands waits for the last one, except in zsh after an earlier operand failed" {
  probe_wait operands
  case $(lab_shell_family) in
    bash | dash | ksh93 | busybox | mksh | posh | yash)
      [ "$(val status)" = 0 ]
      [ "$(val last_alive)" = no ]
      ;;
    zsh | zsh-sh)
      # zsh 5.9 (Src/jobs.c, bin_fg) skips the wait for an operand while retval is still non-zero
      # from the previous one, and returns that earlier status.
      [ "$(val status)" = 5 ]
      [ "$(val last_alive)" = yes ]
      ;;
    *) false ;;
  esac
}

@test "wait PID reports a status for a child that finished long before wait ran" {
  probe_wait jobspec_late
  [ "$(val pid_after_exit)" = 4 ]
}

@test "the second wait for one PID: remembered in dash, BusyBox and non-POSIX bash, 127 elsewhere" {
  probe_wait reuse
  [ "$(val first)" = 42 ]
  case $(lab_shell_family) in
    bash)
      posix=$(is_bash_posix)
      if [ "$posix" = yes ]; then
        [ "$(val second)" = 127 ]
      else
        [ "$(val second)" = 42 ]
      fi
      ;;
    dash | busybox) [ "$(val second)" = 42 ] ;;
    zsh | zsh-sh | ksh93 | yash | mksh | posh) [ "$(val second)" = 127 ] ;;
    *) false ;;
  esac
}

@test "bare wait consumes all statuses in bash and yash, and only running jobs in mksh and posh" {
  probe_wait forget
  [ "$(val live_at_entry)" = yes ]
  [ "$(val bare)" = 0 ]
  [ "$(val live_at_return)" = no ]
  case $(lab_shell_family) in
    bash | yash)
      [ "$(val running_after_bare)" = 127 ]
      [ "$(val done_after_bare)" = 127 ]
      ;;
    mksh | posh)
      [ "$(val running_after_bare)" = 127 ]
      [ "$(val done_after_bare)" = 6 ]
      ;;
    dash | busybox | ksh93 | zsh | zsh-sh)
      [ "$(val running_after_bare)" = 5 ]
      [ "$(val done_after_bare)" = 6 ]
      ;;
    *) false ;;
  esac
}

@test "wait inside a subshell cannot wait for the parent's job" {
  probe_wait subshell
  [ "$(val sub_pid)" = 127 ]
  [ "$(val alive_after_pid)" = yes ]
  [ "$(val sub_all)" = 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | mksh | posh | yash)
      # A bare wait in a subshell returns at once: the 3 s child is still alive.
      [ "$(val alive_after_bare)" = yes ]
      ;;
    ksh93)
      # A virtual subshell still shares the kernel child list. job_wait(-1) reaps that list.
      [ "$(val alive_after_bare)" = no ]
      ;;
    *) false ;;
  esac
}

@test "wait %% waits for the current job even though job control is off" {
  probe_wait jobspec
  [ "$(val first)" = 4 ]
  [ "$(val second)" = 6 ]
}

@test "job number %1 names the first job except in zsh scripts, where a compound command holds slot 1" {
  probe_wait jobnum
  case $(lab_shell_family) in
    bash | dash | ksh93 | busybox | mksh | posh | yash) [ "$(val percent1)" = 4 ] ;;
    zsh | zsh-sh) [ "$(val percent1)" = 127 ] ;;
    *) false ;;
  esac
}

@test "a completed job and a saved PID can have different wait results" {
  probe_wait jobspec_late
  [ "$(val pid_after_exit)" = 4 ]
  case $(lab_shell_family) in
    bash | dash | busybox | mksh | posh | yash) [ "$(val spec_after_exit)" = 6 ] ;;
    zsh | zsh-sh) [ "$(val spec_after_exit)" = 127 ] ;;
    ksh93) [ "$(val spec_after_exit)" = 0 ] ;;
    *) false ;;
  esac
}

@test "\$! of an async pipeline is its last command, so wait reports that command's status" {
  probe_wait pipeline
  [ "$(val last_stage)" = 4 ]
  [ -n "$(val last_pid)" ]
  [ "$(val async_pid)" = "$(val last_pid)" ]
}

@test "a trapped signal ends wait at once, the trap runs, and the child is left running" {
  probe_wait trap
  [ "$(val trap)" = yes ]
  [ "$(val child_alive)" = yes ]
  rc=$(val rc)
  case $(lab_shell_family) in
    bash | dash | zsh | zsh-sh | busybox | mksh | posh) [ "$rc" = 143 ] ;;
    ksh93) [ "$rc" = 1 ] ;;
    yash) [ "$rc" = 399 ] ;;
    *) false ;;
  esac
}

@test "wait reports a child killed by a signal as 128+N, 256+N in ksh93 and 384+N in yash" {
  probe_wait signal
  case $(lab_shell_family) in
    bash | dash | zsh | zsh-sh | busybox | mksh | posh)
      [ "$(val term)" = 143 ]
      [ "$(val kill)" = 137 ]
      ;;
    ksh93)
      [ "$(val term)" = 271 ]
      [ "$(val kill)" = 265 ]
      ;;
    yash)
      [ "$(val term)" = 399 ]
      [ "$(val kill)" = 393 ]
      ;;
    *) false ;;
  esac
}

@test "a shell that ends right after & does not wait for the job" {
  probe_wait exit
  [ "$output" = launched ]
  # The child sleeps 2 s before creating the file, so the shell has exited well before it exists.
  [ ! -e "$BATS_TEST_TMPDIR/done" ]
  lab_poll 10 test -e "$BATS_TEST_TMPDIR/done"
}

@test "an async command's stdin is /dev/null with job control off, except in zsh" {
  probe_async list
  # The control: the shell's own stdin is the regular file, so "devnull" must come from the shell.
  case $(line foreground) in
    "stdin=file "*) ;;
    *) false ;;
  esac
  case $(line async-redirected) in
    "stdin=file "*) ;;
    *) false ;;
  esac
  case $(lab_shell_family) in
    bash | dash | ksh93 | busybox | mksh | posh | yash)
      case $(line async) in
        "stdin=devnull "*) ;;
        *) false ;;
      esac
      case $(line async-group) in
        "stdin=devnull "*) ;;
        *) false ;;
      esac
      ;;
    zsh | zsh-sh)
      # zsh 5.9 (Src/exec.c, entersubsh) opens /dev/null only when fd 0 is a terminal.
      case $(line async) in
        "stdin=file "*) ;;
        *) false ;;
      esac
      case $(line async-group) in
        "stdin=file "*) ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "an exec'd async command inherits the shell family's SIGINT, SIGQUIT and SIGTERM dispositions" {
  probe_async list
  case $(line foreground) in
    *" int=default quit=default term=default") ;;
    *) false ;;
  esac
  case $(lab_shell_family) in
    bash | dash | zsh | zsh-sh | ksh93 | busybox | yash)
      expected="int=ignored quit=ignored term=default"
      ;;
    posh)
      expected="int=default quit=default term=default"
      ;;
    mksh)
      case $(lab_shell_version) in
        *2020/10/31*) expected="int=default quit=default term=default" ;;
        *2025/04/26*) expected="int=ignored quit=ignored term=default" ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
  case $(line async) in
    *" $expected") ;;
    *) false ;;
  esac
  case $(line async-redirected) in
    *" $expected") ;;
    *) false ;;
  esac
}

@test "in an async pipeline only stage 1 can get /dev/null, and bash and zsh do not give it" {
  probe_async pipeline
  # Stage 2 receives the pipeline endpoint, a pipe or a ksh93 socketpair endpoint.
  case $(line stage2) in
    "stdin=stream "*) ;;
    *) false ;;
  esac
  case $(lab_shell_family) in
    bash | zsh | zsh-sh)
      case $(line stage1) in
        "stdin=file "*) ;;
        *) false ;;
      esac
      ;;
    dash | ksh93 | busybox | mksh | posh | yash)
      case $(line stage1) in
        "stdin=devnull "*) ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "reap.sh reports every status in launch order, and the tasks run concurrently" {
  start=$(date +%s)
  run_lab "$LAB/reap.sh" a:3:0 b:0:3 c:3:9
  end=$(date +%s)
  [ "$status" -eq 1 ]
  expected=$(printf '%s\n' 'a status=0' 'b status=3' 'c status=9' 'summary: 3 tasks, 2 failed')
  [ "$output" = "$expected" ]
  # Sequential execution takes 6 s. A 3 s concurrent run has room for clock rounding and stalls.
  [ $((end - start)) -lt 6 ]
}

@test "reap.sh exits 0 when every task succeeds" {
  run_lab "$LAB/reap.sh" x:0:0 y:0:0
  [ "$status" -eq 0 ]
  expected=$(printf '%s\n' 'x status=0' 'y status=0' 'summary: 2 tasks, 0 failed')
  [ "$output" = "$expected" ]
}

@test "reap.sh refuses a missing task list and a malformed task with status 2" {
  run_lab "$LAB/reap.sh"
  [ "$status" -eq 2 ]
  run_lab "$LAB/reap.sh" bad:x:0
  [ "$status" -eq 2 ]
  run_lab "$LAB/reap.sh" bad:0:
  [ "$status" -eq 2 ]
  run_lab "$LAB/reap.sh" bad
  [ "$status" -eq 2 ]
}

@test "a command substitution waits for a background child that still holds its pipe, though nobody waits for the child" {
  probe_wait cmdsub_held
  [ "$(val captured)" = hi ]
  [ "$(val done_at_return)" = yes ]
}

@test "redirecting the background child's output lets command substitution return early except in ksh93u+m 1.0.10" {
  probe_wait cmdsub_quiet
  lab_poll 10 test -e "$BATS_TEST_TMPDIR/done"
  [ "$(val captured)" = hi ]
  case $(lab_shell_family) in
    ksh93)
      case $(lab_shell_version) in
        *93u+m*) [ "$(val done_at_return)" = yes ] ;;
        *"93u+ 2012-08-01"*) [ "$(val done_at_return)" = no ] ;;
        *) false ;;
      esac
      ;;
    bash | dash | busybox | mksh | posh | yash | zsh | zsh-sh)
      [ "$(val done_at_return)" = no ]
      ;;
    *) false ;;
  esac
}
