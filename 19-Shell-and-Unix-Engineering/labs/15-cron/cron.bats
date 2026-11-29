#!/usr/bin/env bats
# Tests for the cron lab: a model of how cron reads time fields (cronspec.awk, cronmatch.sh) and a
# model of the environment and I/O contract of one job (cronexec.c, probe.c).
# The shell under test only drives the harness; the job shell is the system /bin/sh, so these
# tests assert the same values in every shell family.
# shellcheck disable=SC2016 # job strings and probe code run in another shell, so they must not expand here

setup() {
  load ../lib/lab
  LAB="$BATS_TEST_DIRNAME"
  CRONMATCH="$LAB/cronmatch.sh"
  mkdir -p "$BATS_TEST_TMPDIR/home" "$BATS_TEST_TMPDIR/other"
  JOBHOME=$(cd "$BATS_TEST_TMPDIR/home" && pwd -P)
  OTHERHOME=$(cd "$BATS_TEST_TMPDIR/other" && pwd -P)
}

build_tools() {
  "${CC:-cc}" -O1 -Wall -Wextra -Werror -o "$BATS_TEST_TMPDIR/cronexec" "$LAB/cronexec.c"
  "${CC:-cc}" -O1 -Wall -Wextra -Werror -o "$BATS_TEST_TMPDIR/probe" "$LAB/probe.c"
}

# job [OPTION...] FIELD: run one crontab command field through cronexec, started from the shell
# under test with a secret exported, so a job that inherited the parent environment would show it.
job() {
  run_lab_c 'CRON_PARENT_SECRET=leaked; export CRON_PARENT_SECRET; exec "$@"' cronexec "$BATS_TEST_TMPDIR/cronexec" -H "$JOBHOME" "$@"
}

# --- time fields: what the five fields select ---

@test "a step after an asterisk restarts at the field minimum, so */35 fires at 0 and 35 only" {
  run_lab "$CRONMATCH" expand '*/35 * * * *'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "minute: 0 35" ]
  run_lab "$CRONMATCH" fires '*/35 * * * *' 1 1 4
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 48 ]
  [ "${lines[*]:0:4}" = "00:00 00:35 01:00 01:35" ]
}

@test "a step larger than the field is accepted with a warning and selects only the minimum" {
  run_lab "$CRONMATCH" expand '*/70 * * * *'
  [ "$status" -eq 0 ]
  case $output in
    *"warning: step size 70 higher than possible maximum of 59"*) ;;
    *) false ;;
  esac
  case $output in
    *"minute: 0"$'\n'"hour: "*) ;;
    *) false ;;
  esac
}

@test "day-of-month and day-of-week combine with OR when both are restricted" {
  # 2026-01-15 is a Thursday, 2026-01-05 a Monday, 2026-01-06 a Tuesday
  run_lab "$CRONMATCH" match '0 0 1,15 * 1' 0 0 15 1 4
  [ "$output" = match ]
  run_lab "$CRONMATCH" match '0 0 1,15 * 1' 0 0 5 1 1
  [ "$output" = match ]
  run_lab "$CRONMATCH" match '0 0 1,15 * 1' 0 0 6 1 2
  [ "$output" = nomatch ]
}

@test "a day field that starts with an asterisk switches the day rule to AND, even for */2" {
  # 2026-01-04 is a Sunday on an even day; */2 in day-of-month means 1,3,5,...
  run_lab "$CRONMATCH" expand '0 0 */2 * sun'
  [ "$status" -eq 0 ]
  case $output in
    *"dom: 1 3 5 7 9 11 13 15 17 19 21 23 25 27 29 31"*"stars: dom=1 dow=0"*) ;;
    *) false ;;
  esac
  run_lab "$CRONMATCH" match '0 0 */2 * sun' 0 0 11 1 0
  [ "$output" = match ]
  run_lab "$CRONMATCH" match '0 0 */2 * sun' 0 0 4 1 0
  [ "$output" = nomatch ]
  run_lab "$CRONMATCH" match '0 0 */2 * sun' 0 0 5 1 1
  [ "$output" = nomatch ]
}

@test "day-of-week 0 and 7 are both Sunday, and a range may end at 0" {
  run_lab "$CRONMATCH" match '0 0 * * 7' 0 0 4 1 0
  [ "$output" = match ]
  run_lab "$CRONMATCH" expand '0 0 * * 5-0'
  [ "$status" -eq 0 ]
  case $output in
    *"dow: 0 5 6 7"*) ;;
    *) false ;;
  esac
}

@test "month and weekday names are case-insensitive three-letter names and may form ranges" {
  run_lab "$CRONMATCH" expand '0 0 * JAN-mar mon-FRI'
  [ "$status" -eq 0 ]
  case $output in
    *"month: 1 2 3"*"dow: 1 2 3 4 5"*) ;;
    *) false ;;
  esac
}

@test "malformed specs are rejected with status 2 and a valid control is accepted" {
  run_lab "$CRONMATCH" expand '5 4 * * *'
  [ "$status" -eq 0 ]
  while IFS= read -r spec; do
    run_lab "$CRONMATCH" expand "$spec" </dev/null
    if [ "$status" -ne 2 ]; then
      echo "accepted: $spec"
      false
    fi
  done <<'EOF'
60 * * * *
* 24 * * *
* * 0 * *
* * 32 * *
* * * 0 *
* * * 13 *
* * * * 8
*/0 * * * *
5-3 * * * *
5/2 * * * *
1,,2 * * * *
1, * * * *
0 0 L * *
0 0 ? * *
* * * *
* * * * * *
@fortnightly
EOF
}

@test "nicknames are textual shortcuts for fixed five-field specs, and @reboot never matches a time" {
  for pair in '@hourly|0 * * * *' '@daily|0 0 * * *' '@midnight|@daily' '@weekly|0 0 * * 0' '@monthly|0 0 1 * *' '@yearly|0 0 1 1 *' '@annually|@yearly'; do
    nick=${pair%%|*}
    full=${pair#*|}
    run_lab "$CRONMATCH" expand "$nick"
    [ "$status" -eq 0 ]
    got=$output
    run_lab "$CRONMATCH" expand "$full"
    [ "$status" -eq 0 ]
    [ "$got" = "$output" ]
  done
  run_lab "$CRONMATCH" expand '@reboot'
  [ "$output" = reboot ]
  run_lab "$CRONMATCH" match '@reboot' 0 0 1 1 4
  [ "$output" = nomatch ]
}

@test "every awk installed here gives the same answer for a spec that uses every feature" {
  spec='1-10/3,50 */6 1,15 jan-mar,dec mon-fri'
  run_lab "$CRONMATCH" expand "$spec"
  [ "$status" -eq 0 ]
  want=$output
  case $want in
    "minute: 1 4 7 10 50"*) ;;
    *) false ;;
  esac
  seen=0
  awks=$(lab_awks)
  while IFS= read -r awkcmd; do
    export CRON_AWK="$awkcmd"
    run_lab "$CRONMATCH" expand "$spec" </dev/null
    [ "$status" -eq 0 ]
    [ "$output" = "$want" ]
    seen=$((seen + 1))
  done <<EOF
$awks
EOF
  [ "$seen" -ge 1 ]
}

@test "wakeups are classified by how late the clock is, with thresholds at 5 and 180 minutes" {
  for pair in '1|normal' '2|small' '5|small' '6|medium' '180|medium' '181|large' '0|negative' '-3|negative' '-180|negative' '-181|large'; do
    run_lab "$CRONMATCH" jump "${pair%%|*}"
    [ "$status" -eq 0 ]
    [ "$output" = "${pair#*|}" ]
  done
}

# --- one job: environment, working directory, input, output ---

@test "the job environment is built from scratch: defaults appear, the parent environment does not" {
  build_tools
  job -u lab -p /usr/bin:/bin 'echo "$HOME|$LOGNAME|$USER|$SHELL|$PATH|${CRON_PARENT_SECRET-unset}"'
  [ "$status" -eq 0 ]
  case $output in
    "$JOBHOME|lab|lab|/bin/sh|/usr/bin:/bin|unset"$'\n[cronexec] status=0 bytes='*" mail=lab") ;;
    *) false ;;
  esac
}

@test "settings in the crontab override HOME and PATH and move the working directory, but not LOGNAME" {
  build_tools
  job -e "HOME=$OTHERHOME" -e PATH=/custom/bin -e LOGNAME=evil 'echo "$HOME|$LOGNAME|$PATH"; pwd -P'
  [ "$status" -eq 0 ]
  case $output in
    "$OTHERHOME|lab|/custom/bin"$'\n'"$OTHERHOME"$'\n[cronexec] status=0 '*) ;;
    *) false ;;
  esac
}

@test "the job starts in the home directory" {
  build_tools
  job 'pwd -P'
  [ "$status" -eq 0 ]
  case $output in
    "$JOBHOME"$'\n[cronexec] status=0 '*) ;;
    *) false ;;
  esac
}

@test "the job has no terminal on stdin or stdout, and stdin is already at end of file" {
  build_tools
  job 'if [ -t 0 ]; then echo tty0; else echo notty0; fi; if [ -t 1 ]; then echo tty1; else echo notty1; fi; cat | wc -c | tr -d " "'
  [ "$status" -eq 0 ]
  case $output in
    "notty0"$'\n'"notty1"$'\n'"0"$'\n[cronexec] status=0 '*) ;;
    *) false ;;
  esac
}

@test "stdout and stderr share one pipe, so their order is preserved" {
  build_tools
  job 'echo out1; echo err1 >&2; echo out2'
  [ "$status" -eq 0 ]
  case $output in
    "out1"$'\n'"err1"$'\n'"out2"$'\n[cronexec] status=0 bytes=15 '*) ;;
    *) false ;;
  esac
}

@test "the job is a session leader and process group leader, unlike a normal child of a shell" {
  build_tools
  job "exec $BATS_TEST_TMPDIR/probe"
  [ "$status" -eq 0 ]
  case $output in
    "sid_is_pid=1 pgid_is_pid=1"$'\n[cronexec] status=0 '*) ;;
    *) false ;;
  esac
  run_lab_c '"$1"' x "$BATS_TEST_TMPDIR/probe"
  [ "$status" -eq 0 ]
  [ "$output" = "sid_is_pid=0 pgid_is_pid=0" ]
}

@test "the command is run as SHELL -c COMMAND, so a different SHELL sees the whole text as one argument" {
  build_tools
  fake="$BATS_TEST_TMPDIR/fakeshell"
  printf '#!/bin/sh\nprintf "argc=%%s arg1=%%s\\n" "$#" "$1"\nprintf "cmd=%%s\\n" "$2"\n' >"$fake"
  chmod +x "$fake"
  job -s "$fake" 'echo hello; echo world'
  [ "$status" -eq 0 ]
  case $output in
    "argc=2 arg1=-c"$'\ncmd=echo hello; echo world\n[cronexec] status=0 '*) ;;
    *) false ;;
  esac
}

# --- the percent sign ---

@test "an unescaped percent ends the command and the rest becomes standard input, one line per percent" {
  build_tools
  job 'cat%line one%line two'
  [ "$status" -eq 0 ]
  case $output in
    "line one"$'\nline two\n[cronexec] status=0 bytes=18 '*) ;;
    *) false ;;
  esac
}

@test "a backslash-escaped percent is a literal percent in the command" {
  build_tools
  job 'echo 100\%'
  [ "$status" -eq 0 ]
  case $output in
    "100%"$'\n[cronexec] status=0 bytes=5 '*) ;;
    *) false ;;
  esac
}

@test "date +%Y in a crontab breaks the command at the percent and the escaped form works" {
  build_tools
  job 'echo $(date +%Y)'
  [ "$status" -eq 0 ]
  case $output in
    *"status=0 "*) false ;;
    *"[cronexec] status="*) ;;
    *) false ;;
  esac
  job 'echo $(date +\%Y)'
  [ "$status" -eq 0 ]
  case $output in
    [0-9][0-9][0-9][0-9]$'\n[cronexec] status=0 bytes=5 '*) ;;
    *) false ;;
  esac
}

# --- output, mail and exit status ---

@test "output decides mail: silent success sends nothing, any output goes to the owner, MAILTO overrides" {
  build_tools
  job 'true'
  case $output in
    "[cronexec] status=0 bytes=0 mail=none") ;;
    *) false ;;
  esac
  job 'echo hi'
  case $output in
    "hi"$'\n[cronexec] status=0 bytes=3 mail=lab') ;;
    *) false ;;
  esac
  job -m ops@example.test 'echo hi'
  case $output in
    "hi"$'\n[cronexec] status=0 bytes=3 mail=ops@example.test') ;;
    *) false ;;
  esac
  job -m '' 'echo hi'
  case $output in
    "hi"$'\n[cronexec] status=0 bytes=3 mail=none') ;;
    *) false ;;
  esac
  job -m 'bad;rm' 'echo hi'
  case $output in
    "hi"$'\n[cronexec] status=0 bytes=3 mail=none') ;;
    *) false ;;
  esac
}

@test "a failing job with no output is silent: the exit status alone triggers nothing" {
  build_tools
  job 'exit 3'
  case $output in
    "[cronexec] status=3 bytes=0 mail=none") ;;
    *) false ;;
  esac
}

@test "the -n option mails output only when the job fails" {
  build_tools
  job -n 'echo hi'
  case $output in
    "hi"$'\n[cronexec] status=0 bytes=3 mail=none') ;;
    *) false ;;
  esac
  job -n 'echo hi; exit 3'
  case $output in
    "hi"$'\n[cronexec] status=3 bytes=3 mail=lab') ;;
    *) false ;;
  esac
}

@test "a job killed by a signal is reported as 128 plus the signal number" {
  build_tools
  job 'kill -TERM $$'
  case $output in
    "[cronexec] status=143 bytes=0 mail=none") ;;
    *) false ;;
  esac
}
