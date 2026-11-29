#!/usr/bin/env bats
# Tests for service-result.sh, the model of how systemd classifies the end of a service's main
# process, and for how real shells end (through the wait-status helper, which reports a process as
# "exited N" or "killed NAME" the way $EXIT_CODE and $EXIT_STATUS do).

setup_file() {
  "${CC:-cc}" -Wall -Wextra -Werror -O1 -o "$BATS_FILE_TMPDIR/wait-status" "$BATS_TEST_DIRNAME/wait-status.c"
}

setup() {
  load ../lib/lab
  MODEL="$BATS_TEST_DIRNAME/service-result.sh"
  UNDER="$BATS_TEST_DIRNAME/under.sh"
  WS="$BATS_FILE_TMPDIR/wait-status"
}

# Table 1 of systemd.service(5): one row per exit cause, the policies that restart it.
# Format: POLICY CAUSE DETAIL EXPECTED-RESULT EXPECTED-RESTART
@test "Table 1 of systemd.service(5): every Restart= policy against every exit cause" {
  local policy cause detail result restart
  local rows="
no exited 0 success no
no exited 1 exit-code no
no killed SEGV signal no
no timeout - timeout no
no watchdog - watchdog no
no oom-kill - oom-kill no
always exited 0 success yes
always exited 1 exit-code yes
always killed SEGV signal yes
always timeout - timeout yes
always watchdog - watchdog yes
always oom-kill - oom-kill yes
on-success exited 0 success yes
on-success killed TERM success yes
on-success exited 1 exit-code no
on-success killed SEGV signal no
on-success timeout - timeout no
on-success watchdog - watchdog no
on-success oom-kill - oom-kill no
on-failure exited 0 success no
on-failure killed TERM success no
on-failure exited 1 exit-code yes
on-failure killed SEGV signal yes
on-failure timeout - timeout yes
on-failure watchdog - watchdog yes
on-failure oom-kill - oom-kill yes
on-abnormal exited 0 success no
on-abnormal exited 1 exit-code no
on-abnormal killed SEGV signal yes
on-abnormal timeout - timeout yes
on-abnormal watchdog - watchdog yes
on-abnormal oom-kill - oom-kill yes
on-abort exited 0 success no
on-abort exited 1 exit-code no
on-abort killed SEGV signal yes
on-abort timeout - timeout no
on-abort watchdog - watchdog no
on-abort oom-kill - oom-kill no
on-watchdog exited 0 success no
on-watchdog exited 1 exit-code no
on-watchdog killed SEGV signal no
on-watchdog timeout - timeout no
on-watchdog watchdog - watchdog yes
on-watchdog oom-kill - oom-kill no
"
  while read -r policy cause detail result restart; do
    [ -n "$policy" ] || continue
    if [ "$detail" = "-" ]; then detail=""; fi
    run_lab "$MODEL" decide "$policy" "$cause" "$detail"
    [ "$status" -eq 0 ]
    [ "$output" = "result=$result
restart=$restart" ]
  done <<<"$rows"
}

@test "the four signals HUP INT TERM PIPE are a clean stop, any other signal is not" {
  local sig
  for sig in HUP INT TERM PIPE; do
    run_lab "$MODEL" decide on-failure killed "$sig"
    [ "$status" -eq 0 ]
    [ "$output" = "result=success
restart=no" ]
  done
  for sig in KILL SEGV USR1 ABRT; do
    run_lab "$MODEL" decide on-failure killed "$sig"
    [ "$status" -eq 0 ]
    [ "$output" = "result=signal
restart=yes" ]
  done
}

@test "a core dump is its own result and counts as an unclean signal" {
  run_lab "$MODEL" decide on-abort dumped SEGV
  [ "$status" -eq 0 ]
  [ "$output" = "result=core-dump
restart=yes" ]
}

@test "Type=oneshot has no clean signals, and always and on-success are rejected for it" {
  run_lab "$MODEL" decide -t oneshot on-failure killed TERM
  [ "$status" -eq 0 ]
  [ "$output" = "result=signal
restart=yes" ]
  run_lab "$MODEL" decide -t oneshot always exited 0
  [ "$status" -eq 2 ]
  run_lab "$MODEL" decide -t oneshot on-success exited 0
  [ "$status" -eq 2 ]
}

@test "SuccessExitStatus= turns a status or signal into a clean end" {
  run_lab "$MODEL" decide -S 'TEMPFAIL 250 SIGKILL' on-failure exited 75
  [ "$status" -eq 0 ]
  [ "$output" = "result=success
restart=no" ]
  run_lab "$MODEL" decide -S 'TEMPFAIL 250 SIGKILL' on-failure exited 250
  [ "$output" = "result=success
restart=no" ]
  run_lab "$MODEL" decide -S 'TEMPFAIL 250 SIGKILL' on-failure killed KILL
  [ "$output" = "result=success
restart=no" ]
  run_lab "$MODEL" decide -S 'TEMPFAIL 250 SIGKILL' on-failure exited 76
  [ "$output" = "result=exit-code
restart=yes" ]
}

@test "RestartPreventExitStatus= and RestartForceExitStatus= override the policy" {
  run_lab "$MODEL" decide -P 'TEMPFAIL' always exited 75
  [ "$output" = "result=exit-code
restart=no" ]
  run_lab "$MODEL" decide -F 'TEMPFAIL' no exited 75
  [ "$output" = "result=exit-code
restart=yes" ]
}

@test "every exit status name in the systemd.exec(5) tables maps back to its number" {
  run_lab "$MODEL" selftest
  [ "$status" -eq 0 ]
  # 2 (C library) + 6 (LSB) + 43 (systemd, 200 and above) + 15 (BSD) = 66 rows in the man page tables.
  [ "$output" = "named=66" ]
  run_lab "$MODEL" name 203
  [ "$output" = "EXEC" ]
  run_lab "$MODEL" name 217
  [ "$output" = "USER" ]
  run_lab "$MODEL" name 226
  [ "$output" = "NAMESPACE" ]
  run_lab "$MODEL" name 75
  [ "$output" = "TEMPFAIL" ]
  run_lab "$MODEL" code TEMPFAIL
  [ "$output" = "75" ]
  run_lab "$MODEL" name 143
  [ "$output" = "-" ]
}

@test "a shell that exits 143 is a failure, the same shell killed by TERM is a clean stop" {
  # The shell under test is the main process; wait-status reports what systemd would see.
  run_lab "$UNDER" "$WS" 'exit 143'
  [ "$status" -eq 0 ]
  [ "$output" = "exited 143" ]
  run_lab "$MODEL" decide on-failure exited 143
  [ "$output" = "result=exit-code
restart=yes" ]
  run_lab "$UNDER" "$WS" 'trap "exit 143" TERM; kill -TERM $$'
  [ "$status" -eq 0 ]
  [ "$output" = "exited 143" ]
  run_lab "$UNDER" "$WS" 'kill -TERM $$'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | dash | zsh | zsh-sh | busybox | ksh93 | posh | yash)
      [ "$output" = "killed TERM" ]
      run_lab "$MODEL" decide on-failure killed TERM
      [ "$output" = "result=success
restart=no" ]
      ;;
    mksh)
      # Non-interactive mksh catches SIGTERM; both outcomes are possible and neither is a surprise.
      case $output in
        "killed TERM" | "exited 143") ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "a shell turns a signalled child into exit 143 for its parent, and only ksh93u+ 2012 re-raises the signal" {
  # The inner shell kills itself with TERM; the outer shell turns that into an exit status.
  # Stderr is silenced because some shells print a "Terminated" job notice there.
  # shellcheck disable=SC2016 # this is code for the shell under test, not for bats
  local inner='exec 2>/dev/null; eval "${LAB_SHELL:-sh} -c '\''kill -TERM \$\$'\''"; exit $?'
  run_lab "$UNDER" "$WS" "$inner"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    ksh93)
      # ksh93 reports a signalled child as 256 + N. In ksh93u+ 2012, exiting with 256 + N makes
      # ksh93 kill itself with signal N, so the child's signal reaches the parent again.
      # ksh93u+m dropped that (NEWS 2020-06-08: 'exit x' for x > 256 no longer issues a signal),
      # and 'exit' keeps only the low 8 bits (b_return() in bltins/cflow.c), so 271 becomes 15.
      case $(lab_shell_version) in
        *93u+m*) [ "$output" = "exited 15" ] ;;
        *) [ "$output" = "killed TERM" ] ;;
      esac
      ;;
    bash | dash | zsh | zsh-sh | busybox | mksh | posh | yash)
      [ "$output" = "exited 143" ]
      ;;
    *) false ;;
  esac
}
