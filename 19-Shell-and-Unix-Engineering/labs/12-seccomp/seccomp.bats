#!/usr/bin/env bats
# Tests for seccomp: filter installation, return actions, precedence, inheritance, and shell-visible effects.
# The kernel feature is Linux only; on macOS the tests assert that the platform reports it unavailable.

setup() {
  load ../lib/lab
  SCRIPT="$BATS_TEST_DIRNAME/seccomp_shell.sh"
  PROBE="$BATS_TEST_TMPDIR/seccomp_probe"
  case $(uname -s) in
    Linux)
      ON_LINUX=yes
      "${CC:-cc}" -O1 -Wall -Wextra -pthread -o "$PROBE" "$BATS_TEST_DIRNAME/seccomp_probe.c"
      ;;
    Darwin) ON_LINUX=no ;;
    *) false ;;
  esac
}

# probe MODE [ARG...]: run the compiled probe through the shell under test.
probe() {
  # shellcheck disable=SC2016 # "$@" belongs to the shell under test
  run_lab_c '"$@"' probe "$PROBE" "$@"
}

# assert_no_seccomp_here: the only claim a host without seccomp can prove is that it has none.
assert_no_seccomp_here() {
  run_lab "$SCRIPT" platform
  [ "$status" -eq 0 ]
  [ "$output" = "platform=Darwin seccomp=unavailable" ]
}

@test "the kernel reports whether seccomp exists through its sysctl directory" {
  run_lab "$SCRIPT" platform
  [ "$status" -eq 0 ]
  if [ "$ON_LINUX" = yes ]; then
    [ "$output" = "platform=Linux seccomp=available" ]
  else
    [ "$output" = "platform=Darwin seccomp=unavailable" ]
  fi
}

@test "actions_avail lists the filter actions from most to least restrictive" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  run_lab "$SCRIPT" actions
  [ "$status" -eq 0 ]
  [ "$output" = "actions=kill_process kill_thread trap errno user_notif trace log allow" ]
}

@test "SECCOMP_GET_ACTION_AVAIL accepts the eight actions and rejects an unknown one with EOPNOTSUPP" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  probe action-avail
  [ "$status" -eq 0 ]
  expected=$'kill_process=ok\nkill_thread=ok\ntrap=ok\nerrno=ok\nuser_notif=ok\ntrace=ok\nlog=ok\nallow=ok\nunknown=errno95'
  [ "$output" = "$expected" ]
}

@test "installing a filter sets mode 2, bumps the filter count and sets no_new_privs" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  probe status
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  case ${lines[0]} in
    "before: seccomp=0 filters="* | "before: seccomp=2 filters="*) ;;
    *) false ;;
  esac
  case ${lines[1]} in
    "after: seccomp=2 filters="*" nnp=1 prctl_get=2") ;;
    *) false ;;
  esac
  # Seccomp_filters exists since Linux 5.9 (proc_pid_status(5)); decide by looking for the field.
  run_lab_c 'grep -c "^Seccomp_filters:" /proc/self/status'
  if [ "$output" = 1 ]; then
    probe status
    [ "${lines[2]}" = "filters_delta=1" ]
  else
    probe status
    [ "${lines[2]}" = "filters_delta=n/a" ]
  fi
}

@test "a shell reads the same Seccomp and NoNewPrivs fields as the process it started" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  run_lab "$SCRIPT" fields
  [ "$status" -eq 0 ]
  fields=$output
  case $fields in
    "seccomp=0 filters="* | "seccomp=2 filters="*) ;;
    *) false ;;
  esac
  probe status
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "before: $fields" ]
}

@test "an unprivileged filter needs no_new_privs unless it is already set" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  probe nnp-required
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  case ${lines[0]} in
    "nnp_initial=0")
      [ "${lines[1]}" = "without_nnp: rc=-1 errno=13" ]
      ;;
    "nnp_initial=1")
      [ "${lines[1]}" = "without_nnp: rc=0 errno=0" ]
      ;;
    *) false ;;
  esac
  [ "${lines[2]}" = "with_nnp: rc=0 errno=0" ]
}

@test "SECCOMP_RET_ERRNO returns the data as errno without running the call" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  probe errno 1
  [ "$status" -eq 0 ]
  [ "$output" = "after: denied errno=1" ]
}

@test "SECCOMP_RET_ERRNO data above 4095 is capped at MAX_ERRNO" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  probe errno 65535
  [ "$status" -eq 0 ]
  [ "$output" = "after: denied errno=4095" ]
}

@test "SECCOMP_RET_ERRNO with data 0 makes the call return 0 without running it" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  probe errno 0
  [ "$status" -eq 0 ]
  [ "$output" = "after: rc=0" ]
}

@test "SECCOMP_RET_KILL_PROCESS terminates the process with SIGSYS" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  probe kill
  [ "$status" -eq 0 ]
  [ "$output" = "kill_process: terminated_by_signal=SIGSYS" ]
}

@test "an action value the kernel does not know is treated as KILL_PROCESS" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  probe unknown-action
  [ "$status" -eq 0 ]
  [ "$output" = "unknown_action: terminated_by_signal=SIGSYS" ]
}

@test "SECCOMP_RET_TRAP delivers SIGSYS with si_code, si_errno, si_syscall and si_arch filled in" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  probe trap
  [ "$status" -eq 0 ]
  expected=$'trap_hit=1\nsi_code_is_SYS_SECCOMP=1\nsi_errno=42\nsi_syscall_is_getpid=1\nsi_arch_is_native=1'
  [ "$output" = "$expected" ]
}

@test "a newer allow cannot undo an older errno, and equal actions take the newest data" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  probe precedence
  [ "$status" -eq 0 ]
  expected=$'older_errno_1: denied errno=1\nplus_newer_allow_all: denied errno=1\nplus_newer_errno_13: denied errno=13'
  [ "$output" = "$expected" ]
}

@test "a filter survives fork and execve" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  probe inherit
  [ "$status" -eq 0 ]
  expected=$'parent: denied errno=1\nfork_child: denied errno=1\nfork_child_reaped: exited=0\nexec_child: denied errno=1\nexec_child_reaped: exited=0'
  [ "$output" = "$expected" ]
}

@test "an external command run by a script fails when the filter denies mkdir and mkdirat" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  run_lab "$SCRIPT" deny-mkdir "$PROBE" "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = "denied: status=1 dir_exists=no control_exists=yes" ]
}

@test "a shell reports a child killed by SIGSYS as 128, 256 or 384 plus 31 according to its family" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  run_lab "$SCRIPT" sigsys-status "$PROBE"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | posh | mksh) [ "$output" = "status=159" ] ;;
    ksh93) [ "$output" = "status=287" ] ;;
    yash) [ "$output" = "status=415" ] ;;
    *) false ;;
  esac
}

@test "the total filter length is capped: 7 programs of 4096 instructions fit, the 8th fails with ENOMEM" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  probe limits
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 4 ]
  [ "${lines[1]}" = "len_0: rc=-1 errno=22" ]
  [ "${lines[2]}" = "len_4097: rc=-1 errno=22" ]
  max=${lines[3]#max_filters_4096=}
  max=${max%% *}
  case ${lines[0]} in
    "mode_before=0 existing_filters=0" | "mode_before=0 existing_filters=n/a")
      # Nothing was installed before: 4096 + 6 * (4096 + 4) = 28696 fits, and the eighth would reach 32796 > 32768.
      [ "${lines[3]}" = "max_filters_4096=7 fail_errno=12" ]
      ;;
    "mode_before="*)
      # An inherited filter (for example a container runtime's) already uses part of the 32768-instruction budget.
      [ "$max" -ge 1 ]
      [ "$max" -le 7 ]
      [ "${lines[3]#*fail_errno=}" = 12 ]
      ;;
    *) false ;;
  esac
}

@test "SECCOMP_FILTER_FLAG_TSYNC applies the filter to a thread created earlier" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  probe tsync on
  [ "$status" -eq 0 ]
  [ "$output" = $'tsync=on\npreexisting_thread_getpid: denied errno=1' ]
}

@test "without TSYNC a filter does not reach a thread created earlier" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  probe tsync off
  [ "$status" -eq 0 ]
  [ "$output" = $'tsync=off\npreexisting_thread_getpid: allowed' ]
}

@test "SECCOMP_RET_USER_NOTIF hands the call to a supervisor, which answers with a value or an error" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  probe notif
  [ "$status" -eq 0 ]
  expected=$'sizes_cover_structs=1\nnotif1: nr_is_getpid=1 pid_is_target_tid=1 id_valid=1\nnotif2: nr_is_getpid=1 pid_is_target_tid=1 id_valid=1\nreply1_val_987654321: rc=987654321\nreply2_error_EPERM: denied errno=1'
  [ "$output" = "$expected" ]
}

@test "SECCOMP_RET_USER_NOTIF with no supervisor fails the call with ENOSYS" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  probe notif-gone
  [ "$status" -eq 0 ]
  [ "$output" = "no_supervisor_getpid: denied errno=38" ]
}

@test "a filter sees the full 64-bit argument register although the kernel truncates it to int" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  probe arg-trunc
  [ "$status" -eq 0 ]
  expected=$'full64_filter dup(1): denied errno=1\nfull64_filter dup(0x100000001): allowed\nplus_low32_filter dup(0x100000001): denied errno=1'
  [ "$output" = "$expected" ]
}

@test "strict mode kills with SIGKILL on a disallowed call, and fails with EINVAL once a filter mode is set" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  probe strict
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  case ${lines[0]} in
    "mode_before=0") [ "${lines[1]}" = "strict: terminated_by_signal=SIGKILL" ] ;;
    "mode_before=2") [ "${lines[1]}" = "strict: set_mode_failed errno=22" ] ;;
    *) false ;;
  esac
}

@test "the seccomp mode cannot change from filter to strict" {
  if [ "$ON_LINUX" = no ]; then
    assert_no_seccomp_here
    return 0
  fi
  probe mode-lock
  [ "$status" -eq 0 ]
  [ "$output" = "strict_after_filter: rc=-1 errno=22" ]
}
