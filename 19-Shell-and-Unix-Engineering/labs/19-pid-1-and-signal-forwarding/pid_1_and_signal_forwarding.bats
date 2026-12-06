#!/usr/bin/env bats
# Lab for the note "PID 1 and Signal Forwarding".
# The wrappers (entry-*.sh) run under the shell under test (LAB_SHELL); sigprobe is the application.
# The kernel tests need a PID namespace; where the host refuses one they check the refusal instead.
# shellcheck disable=SC2030,SC2031 # bats run sets output in the test's own shell, which the helpers below read

setup() {
  load ../lib/lab
  LAB_DIR="${BATS_TEST_DIRNAME}"
  LOG="${BATS_TEST_TMPDIR}/app.log"
  MARK="${BATS_TEST_TMPDIR}/mark"
  SIGPROBE="${BATS_TEST_TMPDIR}/sigprobe"
  PID1_PROBE="${BATS_TEST_TMPDIR}/pid1_probe"
  LAB_PIDS=()
  "${CC:-cc}" -Wall -Wextra -Werror -O1 -o "${SIGPROBE}" "${LAB_DIR}/sigprobe.c"
  "${CC:-cc}" -Wall -Wextra -Werror -O1 -o "${PID1_PROBE}" "${LAB_DIR}/pid1_probe.c"
}

teardown() {
  local pid
  for pid in "${LAB_PIDS[@]}"; do
    kill -s KILL "${pid}" 2>/dev/null || :
  done
}

# start_wrapper ARG...: run ARG... under the shell under test in the background; sets WRAPPER_PID.
start_wrapper() {
  lab_shell_words
  "${LAB_SHELL_WORDS[@]}" "$@" >"${BATS_TEST_TMPDIR}/wrapper.out" 2>&1 3>&- &
  WRAPPER_PID=$!
  LAB_PIDS+=("${WRAPPER_PID}")
}

# wait_wrapper: reap the wrapper and set WRAPPER_STATUS to its exit status as the test shell sees it.
wait_wrapper() {
  WRAPPER_STATUS=0
  wait "${WRAPPER_PID}" || WRAPPER_STATUS=$?
}

log_has() { grep -qF -- "$1" "${LOG}"; }
log_lacks() { ! log_has "$1"; }

# log_line N: line N of the log.
log_line() { awk -v n="$1" 'NR == n { print; exit }' "${LOG}"; }

# log_from N: the log from line N on, each line followed by "|".
log_from() { awk -v n="$1" 'NR >= n { printf "%s|", $0 }' "${LOG}"; }

app_pid() { awk '/^READY pid=/ { sub(/^pid=/, "", $2); print $2; exit }' "${LOG}"; }
app_ppid() { awk '/^READY pid=/ { sub(/^ppid=/, "", $3); print $3; exit }' "${LOG}"; }

# wait_ready: wait for the application to log READY, then remember its PID in APP_PID.
wait_ready() {
  lab_poll 5 log_has READY
  APP_PID=$(app_pid)
  LAB_PIDS+=("${APP_PID}")
}

@test "exec form: the application keeps the wrapper's PID and receives the signal itself" {
  start_wrapper "${LAB_DIR}/entry-exec.sh" "${SIGPROBE}" "${LOG}"
  wait_ready
  [ "${APP_PID}" = "${WRAPPER_PID}" ]
  logged=$(awk '/^WRAPPER pid=/ { sub(/^WRAPPER pid=/, ""); print }' "${LOG}")
  [ "${logged}" = "${WRAPPER_PID}" ]
  kill -s TERM "${WRAPPER_PID}"
  wait_wrapper
  [ "${WRAPPER_STATUS}" -eq 42 ]
  tail=$(log_from 3)
  [ "${tail}" = "GOT TERM|CLEANUP-DONE|" ]
}

@test "shell form: TERM never reaches the application; the wrapper dies at once, or in mksh and posh when the application ends" {
  start_wrapper "${LAB_DIR}/entry-naive.sh" "${SIGPROBE}" "${LOG}"
  wait_ready
  [ "${APP_PID}" != "${WRAPPER_PID}" ]
  parent=$(app_ppid)
  [ "${parent}" = "${WRAPPER_PID}" ]
  kill -s TERM "${WRAPPER_PID}"
  case $(lab_shell_family) in
    mksh | posh)
      # These pdksh descendants catch TERM themselves and act on it only when the foreground command
      # ends: a second later the wrapper is still there, and it dies with 143 once the application exits.
      sleep 1
      kill -0 "${WRAPPER_PID}"
      kill -s HUP "${APP_PID}"
      wait_wrapper
      [ "${WRAPPER_STATUS}" -eq 143 ]
      log_has "GOT HUP"
      ;;
    bash | dash | zsh | zsh-sh | yash | busybox | ksh93)
      wait_wrapper
      [ "${WRAPPER_STATUS}" -gt 128 ]
      # The application is alive and still handles signals: it answers USR1 after its parent is gone.
      kill -s USR1 "${APP_PID}"
      lab_poll 5 log_has "GOT USR1"
      ;;
    *) false ;;
  esac
  log_lacks "GOT TERM"
  log_lacks "WRAPPER-RESUMED"
}

@test "forwarding wrapper: TERM reaches the application, which finishes, and the wrapper exits with its status" {
  start_wrapper "${LAB_DIR}/entry-forward.sh" "${SIGPROBE}" "${LOG}" 1
  wait_ready
  parent=$(app_ppid)
  [ "${parent}" = "${WRAPPER_PID}" ]
  kill -s TERM "${WRAPPER_PID}"
  wait_wrapper
  [ "${WRAPPER_STATUS}" -eq 42 ]
  tail=$(log_from 2)
  [ "${tail}" = "GOT TERM|CLEANUP-DONE|" ]
}

@test "forwarding wrapper: a non-fatal signal is forwarded and the wrapper keeps waiting for HUP" {
  start_wrapper "${LAB_DIR}/entry-forward.sh" "${SIGPROBE}" "${LOG}"
  wait_ready
  kill -s USR1 "${WRAPPER_PID}"
  lab_poll 5 log_has "GOT USR1"
  kill -s HUP "${WRAPPER_PID}"
  wait_wrapper
  [ "${WRAPPER_STATUS}" -eq 43 ]
  tail=$(log_from 2)
  [ "${tail}" = "GOT USR1|GOT HUP|" ]
}

@test "a wrapper that waits only once exits while the application is still shutting down" {
  start_wrapper "${LAB_DIR}/entry-forward-once.sh" "${SIGPROBE}" "${LOG}" 3
  wait_ready
  kill -s TERM "${WRAPPER_PID}"
  wait_wrapper
  # The application needs 3 s to clean up; the wrapper is gone long before that.
  # The wrapper can exit before the application has logged the forwarded TERM, so wait for that line.
  lab_poll 2 log_has "GOT TERM"
  log_lacks "CLEANUP-DONE"
  case $(lab_shell_family) in
    ksh93) [ "${WRAPPER_STATUS}" -eq 1 ] ;; # ksh93 returns 1 from an interrupted wait
    bash | dash) [ "${WRAPPER_STATUS}" -eq 143 ] ;;
    zsh | zsh-sh | yash | busybox | posh | mksh) [ "${WRAPPER_STATUS}" -gt 128 ] ;;
    *) false ;;
  esac
  # The application was orphaned, not stopped: it finishes on its own.
  lab_poll 8 log_has "CLEANUP-DONE"
}

@test "a trapped signal is deferred until the foreground command completes (POSIX.1-2024 XCU 2.12)" {
  start_wrapper "${LAB_DIR}/entry-trap-defer.sh" "${SIGPROBE}" "${LOG}" "${MARK}" 3
  wait_ready
  [ ! -e "${MARK}" ]
  kill -s TERM "${WRAPPER_PID}"
  wait_wrapper
  [ "${WRAPPER_STATUS}" -eq 0 ]
  [ -e "${MARK}" ]
  tail=$(log_from 2)
  [ "${tail}" = "TRAP-AFTER-FOREGROUND-COMMAND|FOREGROUND-DONE|" ]
}

@test "wait returns early with a status above 128 when a trapped signal arrives, and the child keeps running" {
  start_wrapper "${LAB_DIR}/entry-wait-intr.sh" "${SIGPROBE}" "${LOG}" "${MARK}" 3
  wait_ready
  kill -s TERM "${WRAPPER_PID}"
  wait_wrapper
  [ "${WRAPPER_STATUS}" -eq 0 ]
  [ -e "${MARK}" ]
  # The trap ran right after wait returned and before the next command; the second wait got the real status.
  trap_line=$(log_line 2)
  [ "${trap_line}" = "TRAP-RAN" ]
  second=$(log_line 4)
  [ "${second}" = "SECOND-WAIT status=0" ]
  first=$(log_line 3)
  case ${first} in
    "FIRST-WAIT status="*" child-alive=yes mark=no") ;;
    *) false ;;
  esac
  first_status=${first#FIRST-WAIT status=}
  first_status=${first_status%% *}
  case $(lab_shell_family) in
    ksh93) [ "${first_status}" -eq 1 ] ;;
    bash | dash) [ "${first_status}" -eq 143 ] ;;
    zsh | zsh-sh | yash | busybox | posh | mksh) [ "${first_status}" -gt 128 ] ;;
    *) false ;;
  esac
}

@test "exec keeps an ignored signal ignored but resets a trapped one to its default action" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  caught='trap "echo caught" TERM; exec "$0" nap "$1" "$2" 3'
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  ignored='trap "" TERM; exec "$0" nap "$1" "$2" 3'
  start_wrapper -c "${caught}" "${SIGPROBE}" "${LOG}" "${MARK}"
  wait_ready
  kill -s TERM "${WRAPPER_PID}"
  wait_wrapper
  # The trap did not survive exec: the application died of SIGTERM before creating the mark.
  [ "${WRAPPER_STATUS}" -eq 143 ]
  [ ! -e "${MARK}" ]
  rm -f "${LOG}"
  start_wrapper -c "${ignored}" "${SIGPROBE}" "${LOG}" "${MARK}"
  wait_ready
  kill -s TERM "${WRAPPER_PID}"
  wait_wrapper
  # The ignore survived exec: the application ran to completion.
  [ "${WRAPPER_STATUS}" -eq 0 ]
  [ -e "${MARK}" ]
}

# pidns_refused: the probe was refused a PID namespace; the refusal must be a precise, expected one.
pidns_refused() {
  local os
  os=$(uname -s)
  case ${output} in
    "PIDNS=unavailable errno=EPERM" | "PIDNS=unavailable errno=EACCES" | "PIDNS=unavailable errno=EINVAL" | "PIDNS=unavailable errno=ENOSPC" | "PIDNS=unavailable errno=ENOSYS")
      [ "${os}" = Linux ]
      ;;
    "PIDNS=unsupported os=not-linux")
      [ "${os}" != Linux ]
      ;;
    *) false ;;
  esac
}

@test "kernel: PID 1 of a PID namespace drops same-namespace TERM and KILL unless it has a handler" {
  run "${PID1_PROBE}" same-ns
  [ "${status}" -eq 0 ]
  case ${output} in
    PIDNS=ok*)
      [ "${output}" = "PIDNS=ok
INIT_PID=1
SAME_NS_KILL_RC=0
SAME_NS_DEFAULT_SURVIVED=1
SAME_NS_HANDLER_RAN=1
INIT_EXIT=0" ]
      ;;
    *) pidns_refused ;;
  esac
}

@test "kernel: an orphan is reparented to PID 1, which holds it as a zombie until it waits" {
  run "${PID1_PROBE}" orphan
  [ "${status}" -eq 0 ]
  case ${output} in
    PIDNS=ok*)
      [ "${output}" = "PIDNS=ok
INIT_PID=1
ORPHAN_PPID=1
ORPHAN_ZOMBIE_HELD=1
ORPHAN_REAPED_STATUS=7
INIT_EXIT=0" ]
      ;;
    *) pidns_refused ;;
  esac
}

@test "kernel: from the parent namespace PID 1 ignores TERM until it has a handler, and KILL always works" {
  run "${PID1_PROBE}" ancestor
  [ "${status}" -eq 0 ]
  case ${output} in
    PIDNS=ok*)
      [ "${output}" = "PIDNS=ok
INIT_PID=1
ANCESTOR_TERM_RC=0
ANCESTOR_TERM_DEFAULT_SURVIVED=1
ANCESTOR_HANDLER_RAN=1 SI_PID=0
ANCESTOR_KILL_RC=0
INIT_SIGNAL=9" ]
      ;;
    *) pidns_refused ;;
  esac
}
