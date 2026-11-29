#!/usr/bin/env bats
# Lab for "Job Table and SIGCHLD": what wait, $! and a SIGCHLD trap observe, and the kernel
# facts (coalescing, zombies, SIG_IGN) underneath them.

setup() {
  load ../lib/lab
  LAB=$BATS_TEST_DIRNAME
}

# field NAME: print the value of the NAME=value line in $output.
field() {
  printf '%s\n' "$output" | sed -n "s/^$1=//p"
}

# field_is NAME VALUE: succeed when the NAME=value line in $output has exactly VALUE.
field_is() {
  local got
  got=$(field "$1")
  [ "$got" = "$2" ]
}

# bash_posix: succeed when the bash under test is in POSIX mode (for example when started as sh).
bash_posix() {
  run_lab_c '[ -o posix ]'
  [ "$status" -eq 0 ]
}

# probe MODE: compile the C probe and run it in MODE.
probe() {
  "${CC:-cc}" -std=c99 -Wall -Wextra -Werror -O1 -o "$BATS_TEST_TMPDIR/probe" "$LAB/sigchld_probe.c"
  run "$BATS_TEST_TMPDIR/probe" "$1"
  [ "$status" -eq 0 ]
}

@test "wait returns the exit status of an asynchronous simple command" {
  run_lab "$LAB/wait-status.sh" exit
  [ "$status" -eq 0 ]
  [ "$output" = "status=7" ]
}

@test "the status of an asynchronous pipeline is the status of its last stage" {
  run_lab "$LAB/wait-status.sh" pipeline
  [ "$status" -eq 0 ]
  [ "$output" = "status=2" ]
}

@test "wait reports a child killed by SIGTERM with a shell-specific encoding above 128" {
  run_lab "$LAB/wait-status.sh" signal
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | posh | mksh) [ "$output" = "status=143" ] ;;
    ksh93) [ "$output" = "status=271" ] ;;
    yash) [ "$output" = "status=399" ] ;;
    *) false ;;
  esac
}

@test "wait on a pid that is not a child is 127" {
  run_lab "$LAB/wait-status.sh" unknown
  [ "$status" -eq 0 ]
  [ "$output" = "status=127" ]
}

@test "a subshell does not know its parent's children" {
  run_lab "$LAB/wait-status.sh" subshell
  [ "$status" -eq 0 ]
  field_is in-subshell 127
  field_is in-parent 0
}

@test "a pid that was already waited for is still known in bash outside POSIX mode and in dash" {
  run_lab "$LAB/wait-status.sh" twice
  [ "$status" -eq 0 ]
  first=$(field first)
  second=$(field second)
  [ "$first" = 7 ]
  case $(lab_shell_family) in
    bash)
      if bash_posix; then
        [ "$second" = 127 ]
      else
        [ "$second" = 7 ]
      fi
      ;;
    dash | busybox) [ "$second" = 7 ] ;;
    zsh | zsh-sh | ksh93 | yash | mksh | posh) [ "$second" = 127 ] ;;
    *) false ;;
  esac
}

@test "statuses of unwaited jobs whose pid was read from \$! survive and are retrievable in any order" {
  run_lab "$LAB/wait-status.sh" unwaited
  [ "$status" -eq 0 ]
  field_is c 5
  field_is a 3
  field_is b 4
}

@test "a bare wait returns 0 and then forgets exited jobs in bash and yash but not in dash, zsh, and ksh93" {
  run_lab "$LAB/wait-status.sh" bare-forget
  [ "$status" -eq 0 ]
  field_is bare 0
  case $(lab_shell_family) in
    bash | yash) field_is after 127 ;;
    dash | busybox | zsh | zsh-sh | ksh93 | mksh | posh) field_is after 5 ;;
    *) false ;;
  esac
}

@test "a bare wait keeps the job that \$! names in bash but not in yash" {
  run_lab "$LAB/wait-status.sh" bare-last
  [ "$status" -eq 0 ]
  field_is bare 0
  case $(lab_shell_family) in
    yash) field_is after 127 ;;
    bash | dash | busybox | zsh | zsh-sh | ksh93 | mksh | posh) field_is after 6 ;;
    *) false ;;
  esac
}

@test "a SIGCHLD trap runs once per child in bash 5, once in dash, and never in bash 4 and older or posh" {
  run_lab "$LAB/sigchld-trap.sh" count
  [ "$status" -eq 0 ]
  traps=$(field traps)
  case $(lab_shell_family) in
    bash)
      case $(lab_shell_version) in
        3.*) [ "$traps" -eq 0 ] ;;
        # bash up to 4.4 runs a CHLD trap only when job control is on, which a script lacks.
        4.*) [ "$traps" -eq 0 ] ;;
        5.*) [ "$traps" -eq 6 ] ;;
        *) false ;;
      esac
      ;;
    dash | busybox) [ "$traps" -eq 1 ] ;;
    # posh 0.14.1 accepts trap ... CHLD but never runs it.
    posh) [ "$traps" -eq 0 ] ;;
    # zsh skips the job it is waiting for, so it sees 5 of the 6 exits; ksh93 sees the same 5.
    zsh | zsh-sh | ksh93) [ "$traps" -eq 5 ] ;;
    mksh | yash) [ "$traps" -eq 1 ] ;;
    *) false ;;
  esac
}

@test "a trapped SIGCHLD makes wait return early only in shells that break out of wait" {
  run_lab "$LAB/sigchld-trap.sh" early
  [ "$status" -eq 0 ]
  st=$(field status)
  long=$(field long)
  # POSIX.1-2024 XCU 2.12: returning early means a status above 128 with the job still running.
  if [ "$long" = alive ]; then
    [ "$st" -gt 128 ]
  else
    [ "$st" -eq 0 ]
  fi
  case $(lab_shell_family) in
    dash | busybox | mksh | yash) [ "$long" = alive ] ;;
    zsh | zsh-sh | ksh93 | posh) [ "$long" = dead ] ;;
    bash)
      case $(lab_shell_version) in
        3.*) [ "$long" = dead ] ;;
        *)
          if bash_posix; then
            [ "$long" = alive ]
          else
            [ "$long" = dead ]
          fi
          ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "wait -n returns the status of the first job to finish where it is supported" {
  run_lab "$LAB/wait-n.sh"
  supported=no
  if field_is status 4; then
    supported=yes
    field_is slow alive
  fi
  case $(lab_shell_family) in
    bash)
      case $(lab_shell_version) in
        3.*) [ "$supported" = no ] ;;
        *) [ "$supported" = yes ] ;;
      esac
      ;;
    # BusyBox ash accepts wait -n but skips the job that already exited, so it is "no" here too.
    dash | zsh | zsh-sh | ksh93 | busybox | mksh | yash | posh) [ "$supported" = no ] ;;
    *) false ;;
  esac
}

@test "SIGCHLD is a doorbell: five exits raise one handler call and a single waitpid reaps one child" {
  probe coalesce-single
  field_is children 5
  field_is handler_calls 1
  field_is reaped_in_handler 1
  field_is zombies_left_for_main 4
}

@test "a handler that loops on waitpid with WNOHANG reaps every child behind one signal" {
  probe coalesce-loop
  field_is handler_calls 1
  field_is reaped_in_handler 5
  field_is zombies_left_for_main 0
}

@test "an exited child stays a zombie until it is waited for" {
  probe default
  field_is exited_child_visible yes
  field_is waitpid "pid exit=3"
}

@test "with SIGCHLD ignored the kernel reaps the child and waitpid fails with ECHILD" {
  probe ignore
  field_is exited_child_visible ESRCH
  field_is waitpid "-1 errno=ECHILD"
}
