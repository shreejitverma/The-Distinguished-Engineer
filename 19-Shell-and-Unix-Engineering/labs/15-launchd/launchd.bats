#!/usr/bin/env bats
# Tests for launchd job definitions and launchd's job-management rules.
# The portable tests need only a shell and awk: they build and lint launchd.plist(5) files and
# translate crontab schedules. The live tests bootstrap real jobs into the invoking user's launchd
# domain, so they run only where launchctl and a user domain exist (macOS); on any other host the
# same tests assert that the wrapper refuses to bootstrap, instead of passing silently.
# Measured values in the live tests are from macOS 27.3 (as of 2026-11).

setup() {
  load ../lib/lab
  MKPLIST="$BATS_TEST_DIRNAME/mkplist.sh"
  LINT="$BATS_TEST_DIRNAME/plist_lint.sh"
  CRON="$BATS_TEST_DIRNAME/cron2launchd.sh"
  PROBE="$BATS_TEST_DIRNAME/job_probe.sh"
  SCEN="$BATS_TEST_DIRNAME/job_scenarios.sh"
  CTL="$BATS_TEST_DIRNAME/launchd_ctl.sh"
  LABEL="org.distinguished-engineer.lab.$$.$BATS_TEST_NUMBER"
  PLIST="$BATS_TEST_TMPDIR/$LABEL.plist"
  # A variable set in the test process: a launchd job must not inherit it.
  export LAB_CLIENT_MARKER=set-in-the-client
}

teardown() {
  # Best effort: remove the job, then any stray child a scenario started.
  ctl down "$LABEL" >/dev/null 2>&1 || true
  if [ -s "$BATS_TEST_TMPDIR/child.pid" ]; then
    kill "$(cat "$BATS_TEST_TMPDIR/child.pid")" 2>/dev/null || true
  fi
}

# ctl ARGS...: run launchd_ctl.sh under the shell under test.
ctl() {
  lab_shell_words
  "${LAB_SHELL_WORDS[@]}" "$CTL" "$@"
}

# live_gate: succeed when launchd is usable here. Elsewhere assert the wrapper refuses and fail the
# gate, so the caller returns after a real assertion instead of skipping.
live_gate() {
  if ctl available; then
    return 0
  fi
  run_lab "$CTL" up "$BATS_TEST_TMPDIR/absent.plist"
  [ "$status" -eq 1 ]
  not_darwin
  return 1
}

has_line() { printf '%s\n' "$output" | grep -Fxq -- "$1"; }
# report_value FILE KEY: the value of KEY in a job_probe.sh report.
report_value() { awk -F= -v k="$2" '$1 == k { sub(/^[^=]*=/, ""); print }' "$1"; }
file_nonempty() { [ -s "$1" ]; }
# printed TEXT: the job's `launchctl print` output contains TEXT.
printed() {
  local text
  text=$(ctl print "$LABEL" 2>&1) || return 1
  case $text in
    *"$1"*) return 0 ;;
    *) return 1 ;;
  esac
}
# starts FILE: how many "start" records a scenario wrote.
starts() {
  local n
  n=$(grep -c '^start ' "$1" 2>/dev/null) || n=0
  echo "${n:-0}"
}
at_least_starts() {
  local n
  n=$(starts "$1")
  [ "$n" -ge "$2" ]
}
now_ms() { perl -MTime::HiRes=time -e 'printf "%d\n", time * 1000'; }
pid_alive() { kill -0 "$1" 2>/dev/null; }
pid_gone() { ! kill -0 "$1" 2>/dev/null; }
# list_field N WANT: field N of the last `run ctl list` row equals WANT.
list_field() {
  local got
  got=$(printf "%s\n" "$output" | awk -F "\t" -v n="$1" "{ print \$n }")
  [ "$got" = "$2" ]
}
not_darwin() {
  local os
  os=$(uname -s)
  [ "$os" != Darwin ]
}
# report_is FILE KEY WANT: KEY in a job_probe.sh report has exactly the value WANT.
report_is() {
  local got
  got=$(report_value "$1" "$2")
  [ "$got" = "$3" ]
}
# out_count_is PATTERN N: PATTERN matches exactly N lines of the last `run` output.
out_count_is() {
  local got
  got=$(printf "%s\n" "$output" | grep -c -- "$1") || got=0
  [ "$got" -eq "$2" ]
}
# out_balanced OPEN CLOSE: the last `run` output holds as many OPEN lines as CLOSE lines.
out_balanced() {
  local a b
  a=$(printf "%s\n" "$output" | grep -c -- "$1") || a=0
  b=$(printf "%s\n" "$output" | grep -c -- "$2") || b=0
  [ "$a" -eq "$b" ]
}

# mkjob [mkplist options] PROGRAM [ARG...]: write PLIST for LABEL through mkplist.sh.
mkjob() {
  lab_shell_words
  "${LAB_SHELL_WORDS[@]}" "$MKPLIST" "$@" >"$PLIST"
}

# load_job [mkplist options] PROGRAM [ARG...]: write PLIST and bootstrap it.
load_job() {
  local args=("$@")
  mkjob "${args[@]}"
  ctl up "$PLIST"
}

# cron_case SPEC COUNT: cron2launchd.sh -n prints COUNT for SPEC.
cron_case() {
  run_lab "$CRON" -n "$1"
  [ "$status" -eq 0 ]
  [ "$output" = "$2" ]
}

# ---- portable: plist generation and linting -------------------------------------------------------

@test "mkplist writes one string element per argv entry and escapes XML" {
  run_lab "$MKPLIST" -k -r -a -i 30 -t 5 -x 7 -e 'A=1&2' -w /tmp -o /tmp/o.log -E /tmp/e.log "$LABEL" /bin/echo 'a b' 'x<y&z'
  [ "$status" -eq 0 ]
  has_line "  <string>$LABEL</string>"
  has_line '    <string>/bin/echo</string>'
  has_line '    <string>a b</string>'
  has_line '    <string>x&lt;y&amp;z</string>'
  has_line '    <string>1&amp;2</string>'
  has_line '  <integer>30</integer>'
  has_line '  <integer>5</integer>'
  has_line '  <integer>7</integer>'
  # each boolean option adds its key exactly once
  out_count_is '^  <true/>$' 3
  # the tags balance, so the document is well formed at the level the lint reads
  out_balanced "<dict>" "</dict>"
  out_balanced "<array>" "</array>"
}

@test "mkplist output is accepted by plutil where plutil exists" {
  run_lab "$MKPLIST" -k -i 30 -c 'Minute=30 Hour=2' -e 'A=1&2' "$LABEL" /usr/bin/true 'x<y'
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" >"$PLIST"
  if command -v plutil >/dev/null 2>&1; then
    run plutil -lint "$PLIST"
    [ "$status" -eq 0 ]
    [ "$output" = "$PLIST: OK" ]
    # a plist with a broken tag must be refused, so the check above can fail
    printf '<plist version="1.0"><dict><key>Label</string></dict></plist>\n' >"$BATS_TEST_TMPDIR/broken.plist"
    run plutil -lint "$BATS_TEST_TMPDIR/broken.plist"
    [ "$status" -ne 0 ]
  else
    not_darwin
  fi
}

@test "mkplist rejects a call without a program" {
  run_lab "$MKPLIST" "$LABEL"
  [ "$status" -eq 2 ]
  case $output in
    *usage*) ;;
    *) false ;;
  esac
}

@test "plist_lint accepts a clean job and refuses an unreadable file" {
  mkjob -k -x 10 "$LABEL" /usr/bin/true
  run_lab "$LINT" "$PLIST"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run_lab "$LINT" "$BATS_TEST_TMPDIR/does-not-exist.plist"
  [ "$status" -eq 2 ]
}

@test "plist_lint reports each launchd mistake with its code and severity" {
  # shellcheck disable=SC2088 # the literal tilde is the input under test
  mkjob -P bin/true -k -i 0 -o '~/x.log' -E rel.log -c 'Minute=60 Hour=2 Foo=1' -c 'Day=0' -c 'Weekday=8' -c 'Month=13' -c 'Hour=24' \
    other.label '/bin/echo hi && true'
  run_lab "$LINT" "$PLIST"
  [ "$status" -eq 1 ]
  has_line "$PLIST L003 error Program bin/true is not an absolute path"
  has_line "$PLIST L004 warn ProgramArguments[0] holds shell syntax, but launchd runs no shell"
  has_line "$PLIST L005 error StartInterval must be a positive integer"
  has_line "$PLIST L006 error StartCalendarInterval Minute=60 is outside 0-59"
  has_line "$PLIST L006 error StartCalendarInterval has unknown key Foo"
  has_line "$PLIST L006 error StartCalendarInterval Day=0 is outside 1-31"
  has_line "$PLIST L006 error StartCalendarInterval Weekday=8 is outside 0-7"
  has_line "$PLIST L006 error StartCalendarInterval Month=13 is outside 1-12"
  has_line "$PLIST L006 error StartCalendarInterval Hour=24 is outside 0-23"
  has_line "$PLIST L007 warn KeepAlive true restarts the job after every exit, so the timer key gates nothing"
  has_line "$PLIST L008 warn StandardOutPath starts with ~, which launchd does not expand"
  has_line "$PLIST L009 warn StandardErrorPath is not an absolute path"
  has_line "$PLIST L011 warn file name $LABEL.plist is not the Label other.label.plist"
}

@test "plist_lint reports a missing Label, a missing program, and a non-string environment value" {
  printf '%s\n' '<plist version="1.0">' '<dict>' '  <key>EnvironmentVariables</key>' '  <dict>' '    <key>N</key>' '    <integer>1</integer>' '  </dict>' '</dict>' '</plist>' >"$PLIST"
  run_lab "$LINT" "$PLIST"
  [ "$status" -eq 1 ]
  has_line "$PLIST L010 warn EnvironmentVariables N is not a string, so launchd ignores it"
  has_line "$PLIST L001 error no Label"
  has_line "$PLIST L002 error neither Program nor ProgramArguments"
}

# ---- portable: cron to StartCalendarInterval ------------------------------------------------------

@test "cron2launchd omits wildcards and maps a single time to one dictionary" {
  run_lab "$CRON" '30 2 * * *'
  [ "$status" -eq 0 ]
  [ "$output" = 'Minute=30 Hour=2' ]
  run_lab "$CRON" '* 3 * * *'
  [ "$output" = 'Hour=3' ]
  run_lab "$CRON" '5 4 * 1,7 *'
  [ "$output" = "$(printf 'Minute=5 Hour=4 Month=1\nMinute=5 Hour=4 Month=7')" ]
}

@test "cron2launchd expands steps, ranges and lists into the cross product" {
  run_lab "$CRON" '*/15 * * * *'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'Minute=0\nMinute=15\nMinute=30\nMinute=45')" ]
  run_lab "$CRON" '0 9 * * 1-5'
  [ "$output" = "$(printf 'Minute=0 Hour=9 Weekday=1\nMinute=0 Hour=9 Weekday=2\nMinute=0 Hour=9 Weekday=3\nMinute=0 Hour=9 Weekday=4\nMinute=0 Hour=9 Weekday=5')" ]
  cron_case '*/5 */2 * * *' 144
  cron_case '0 8-17/3 * * *' 4
}

@test "cron2launchd keeps day-of-month and day-of-week as separate dictionaries" {
  run_lab "$CRON" '0 9 1,15 * 1'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'Minute=0 Hour=9 Day=1\nMinute=0 Hour=9 Day=15\nMinute=0 Hour=9 Weekday=1')" ]
  # a union of 3 days and 4 weekdays costs 3 + 4 dictionaries per time, not their product
  cron_case '0 0 1,2,3 * 1-4' 7
}

@test "cron2launchd maps weekday 7 to Sunday and keeps a full weekday range literal" {
  run_lab "$CRON" '0 0 * * 7'
  [ "$output" = 'Minute=0 Hour=0 Weekday=0' ]
  run_lab "$CRON" '0 0 * * 0,7'
  [ "$output" = 'Minute=0 Hour=0 Weekday=0' ]
  # 0-6 names every day, but it is still a restricted field: seven dictionaries, not none
  cron_case '0 0 * * 0-6' 7
}

@test "cron2launchd refuses what launchd cannot express and what is not cron" {
  run_lab "$CRON" '* * * * *'
  [ "$status" -eq 3 ]
  case $output in
    *'use StartInterval 60'*) ;;
    *) false ;;
  esac
  run_lab "$CRON" '0 0 */2 * 1'
  [ "$status" -eq 3 ]
  run_lab "$CRON" '61 * * * *'
  [ "$status" -eq 2 ]
  case $output in
    *'minute: 61 outside 0-59'*) ;;
    *) false ;;
  esac
  run_lab "$CRON" '0 0 1 jan *'
  [ "$status" -eq 2 ]
  run_lab "$CRON" '0 0 1 *'
  [ "$status" -eq 2 ]
  run_lab "$CRON" '0 0 * * 1-5/2'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'Minute=0 Hour=0 Weekday=1\nMinute=0 Hour=0 Weekday=3\nMinute=0 Hour=0 Weekday=5')" ]
}

@test "cron2launchd output feeds mkplist, and the lint accepts every dictionary it produces" {
  run_lab "$CRON" '*/7 1-3 1,2,3 1,6 0-3'
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 378 ]
  # no dictionary is generated twice
  local dups
  dups=$(awk 'seen[$0]++' <<<"$output")
  [ -z "$dups" ]
  local args=() line
  for line in "${lines[@]}"; do
    args+=(-c "$line")
  done
  mkjob "${args[@]}" "$LABEL" /usr/bin/true
  run_lab "$LINT" "$PLIST"
  [ "$status" -eq 0 ]
  local dicts
  dicts=$(grep -c "<dict>" "$PLIST")
  [ "$dicts" -eq 379 ]
}

# ---- live: what launchd does with a job -----------------------------------------------------------

@test "launchctl exists exactly on Darwin and names a user domain there" {
  case $(uname -s) in
    Darwin)
      run command -v launchctl
      [ "$status" -eq 0 ]
      run_lab "$CTL" available
      [ "$status" -eq 0 ]
      run_lab "$CTL" domain
      [ "$status" -eq 0 ]
      [[ $output =~ ^(gui|user)/[0-9]+$ ]]
      ;;
    *)
      run command -v launchctl
      [ "$status" -ne 0 ]
      run_lab "$CTL" available
      [ "$status" -ne 0 ]
      run_lab "$CTL" domain
      [ "$status" -eq 1 ]
      ;;
  esac
}

@test "a job starts with a minimal environment, no terminal input, and its own process group" {
  live_gate || return 0
  local out="$BATS_TEST_TMPDIR/ctx.txt"
  load_job -e LAB_JOB_VAR=from-the-plist "$LABEL" "$PROBE" "$out" 3
  run ctl kick "$LABEL"
  [ "$status" -eq 0 ]
  [[ $output =~ ^[0-9]+$ ]]
  lab_poll 10 file_nonempty "$out"
  report_is "$out" argc 2
  report_is "$out" argv0 "$PROBE"
  report_is "$out" group_leader yes
  report_is "$out" cwd /
  report_is "$out" umask 0022
  report_is "$out" path /usr/bin:/bin:/usr/sbin:/sbin
  report_is "$out" stdin_bytes 0
  report_is "$out" term dumb
  report_is "$out" ppid 1
  local me
  me=$(id -un)
  report_is "$out" user "$me"
  report_is "$out" home "$HOME"
  local names
  names=$(report_value "$out" env_names)
  names=" $names"
  case $names in
    *' LAB_JOB_VAR '*) ;;
    *) false ;;
  esac
  case $names in
    *' XPC_SERVICE_NAME '*) ;;
    *) false ;;
  esac
  # the client's own environment is not inherited
  case $names in
    *' LAB_CLIENT_MARKER '* | *' BATS_TEST_TMPDIR '* | *' LAB_SHELL '*) false ;;
    *) ;;
  esac
  # the job exited with 3 and launchd kept the status
  lab_poll 10 printed 'last exit code = 3'
  run ctl print "$LABEL"
  has_line '	state = not running'
}

@test "WorkingDirectory and StandardOutPath, StandardErrorPath are applied before the program runs" {
  live_gate || return 0
  local want
  want=$(cd "$BATS_TEST_TMPDIR" && pwd -P)
  load_job -w "$BATS_TEST_TMPDIR" -o "$BATS_TEST_TMPDIR/out.txt" -E "$BATS_TEST_TMPDIR/err.txt" "$LABEL" /bin/sh -c 'pwd -P; echo to-stderr >&2'
  ctl kick "$LABEL"
  lab_poll 10 file_nonempty "$BATS_TEST_TMPDIR/err.txt"
  local got_out got_err
  got_out=$(cat "$BATS_TEST_TMPDIR/out.txt")
  got_err=$(cat "$BATS_TEST_TMPDIR/err.txt")
  [ "$got_out" = "$want" ]
  [ "$got_err" = to-stderr ]
}

@test "RunAtLoad starts the job at bootstrap, with no kickstart" {
  live_gate || return 0
  local out="$BATS_TEST_TMPDIR/ctx.txt"
  load_job -r "$LABEL" "$PROBE" "$out"
  lab_poll 10 file_nonempty "$out"
  report_is "$out" argc 1
}

@test "a descendant left in the job's process group is killed when the job exits" {
  live_gate || return 0
  load_job "$LABEL" "$SCEN" orphan "$BATS_TEST_TMPDIR"
  ctl kick "$LABEL"
  lab_poll 10 file_nonempty "$BATS_TEST_TMPDIR/child.pid"
  local child
  child=$(cat "$BATS_TEST_TMPDIR/child.pid")
  # the job has exited (it only starts the sleep), yet the sleep must not outlive it
  lab_poll 10 printed 'last exit code = 0'
  lab_poll 10 pid_gone "$child"
}

@test "AbandonProcessGroup lets the same descendant outlive the job" {
  live_gate || return 0
  load_job -a "$LABEL" "$SCEN" orphan "$BATS_TEST_TMPDIR"
  ctl kick "$LABEL"
  lab_poll 10 file_nonempty "$BATS_TEST_TMPDIR/child.pid"
  local child
  child=$(cat "$BATS_TEST_TMPDIR/child.pid")
  lab_poll 10 printed 'last exit code = 0'
  sleep 2
  pid_alive "$child"
}

@test "a KeepAlive job that exits at once is restarted no sooner than ThrottleInterval, default 10 seconds" {
  live_gate || return 0
  local log="$BATS_TEST_TMPDIR/runs.log"
  load_job -k "$LABEL" "$SCEN" exitnow "$BATS_TEST_TMPDIR"
  lab_poll 40 at_least_starts "$log" 2
  local first second
  first=$(awk 'NR == 1 { print $2 }' "$log")
  second=$(awk 'NR == 2 { print $2 }' "$log")
  [ $((second - first)) -ge 9 ]
  [ $((second - first)) -le 13 ]
  run ctl print "$LABEL"
  has_line '	minimum runtime = 10'
}

@test "ThrottleInterval 1 restarts the same job about once a second" {
  live_gate || return 0
  local log="$BATS_TEST_TMPDIR/runs.log"
  load_job -k -t 1 "$LABEL" "$SCEN" exitnow "$BATS_TEST_TMPDIR"
  lab_poll 15 at_least_starts "$log" 3
  local first third
  first=$(awk 'NR == 1 { print $2 }' "$log")
  third=$(awk 'NR == 3 { print $2 }' "$log")
  [ $((third - first)) -le 6 ]
  run ctl print "$LABEL"
  has_line '	minimum runtime = 1'
}

@test "StartInterval never overlaps a running job and the interval restarts after the job ends" {
  live_gate || return 0
  local log="$BATS_TEST_TMPDIR/runs.log"
  load_job -t 1 -i 2 "$LABEL" "$SCEN" runlog "$BATS_TEST_TMPDIR" 5
  lab_poll 40 at_least_starts "$log" 3
  ctl down "$LABEL"
  # records alternate start, end, start, end, ...: a start never comes before the previous end
  awk '$1 == "start" { if (open) exit 1; open = 1 } $1 == "end" { if (!open) exit 1; open = 0 }' "$log"
  local first second
  first=$(awk 'NR == 1 { print $2 }' "$log")
  second=$(awk '$1 == "start" { n++; if (n == 2) print $2 }' "$log")
  # a 5 s job on a 2 s interval: a timer that ignored the job would restart it after 2 s, one that queued
  # the missed firings would restart it at once after the end (5 s); measured gap is 7 to 8 s
  [ $((second - first)) -ge 6 ]
  [ $((second - first)) -le 12 ]
}

@test "ExitTimeOut sets how long launchd waits between SIGTERM and SIGKILL" {
  live_gate || return 0
  local log="$BATS_TEST_TMPDIR/runs.log" pid t0 t1
  load_job -x 2 "$LABEL" "$SCEN" stubborn "$BATS_TEST_TMPDIR"
  ctl kick "$LABEL"
  lab_poll 10 file_nonempty "$log"
  pid=$(awk 'NR == 1 { print $3 }' "$log")
  pid_alive "$pid"
  t0=$(now_ms)
  ctl down "$LABEL"
  t1=$(now_ms)
  pid_gone "$pid"
  # the job ignores SIGTERM, so only SIGKILL after about 2 s ends it (measured 2.8 s)
  [ $((t1 - t0)) -ge 1900 ]
  [ $((t1 - t0)) -le 4500 ]
}

@test "the default exit timeout is 5 seconds" {
  live_gate || return 0
  local log="$BATS_TEST_TMPDIR/runs.log" pid t0 t1
  load_job "$LABEL" "$SCEN" stubborn "$BATS_TEST_TMPDIR"
  ctl kick "$LABEL"
  lab_poll 10 file_nonempty "$log"
  pid=$(awk 'NR == 1 { print $3 }' "$log")
  run ctl print "$LABEL"
  has_line '	exit timeout = 5'
  t0=$(now_ms)
  ctl down "$LABEL"
  t1=$(now_ms)
  pid_gone "$pid"
  # measured 5.2 s
  [ $((t1 - t0)) -ge 4500 ]
  [ $((t1 - t0)) -le 9000 ]
}

@test "bootstrap refuses a relative Program, a world-writable plist and a label that is already loaded" {
  live_gate || return 0
  mkjob -P bin/true "$LABEL" /usr/bin/true
  run_lab "$CTL" up "$PLIST"
  [ "$status" -eq 5 ]
  mkjob "$LABEL" /usr/bin/true
  chmod 666 "$PLIST"
  run_lab "$CTL" up "$PLIST"
  [ "$status" -eq 5 ]
  chmod 644 "$PLIST"
  run_lab "$CTL" up "$PLIST"
  [ "$status" -eq 0 ]
  run_lab "$CTL" up "$PLIST"
  [ "$status" -eq 5 ]
}

@test "a group-writable plist owned by the user is accepted in the user domain" {
  live_gate || return 0
  mkjob "$LABEL" /usr/bin/true
  chmod 664 "$PLIST"
  run_lab "$CTL" up "$PLIST"
  [ "$status" -eq 0 ]
}

@test "a relative program name in ProgramArguments is found on the standard path" {
  live_gate || return 0
  load_job "$LABEL" true
  ctl kick "$LABEL"
  lab_poll 10 printed 'last exit code = 0'
}

@test "a whole command line in one ProgramArguments element is not run, and launchd reports EX_CONFIG" {
  live_gate || return 0
  load_job "$LABEL" '/bin/echo hi && true'
  ctl kick "$LABEL"
  lab_poll 10 printed 'last exit code = 78: EX_CONFIG'
}

@test "a tilde in StandardOutPath is not expanded, so the job fails with EX_CONFIG" {
  live_gate || return 0
  # shellcheck disable=SC2088 # the literal tilde is the input under test
  load_job -o "~/$LABEL.out" "$LABEL" /bin/echo hi
  ctl kick "$LABEL"
  lab_poll 10 printed 'last exit code = 78: EX_CONFIG'
  [ ! -e "$HOME/$LABEL.out" ]
}

@test "a job killed by a signal is listed with a negative status and a terminating signal" {
  live_gate || return 0
  local log="$BATS_TEST_TMPDIR/runs.log"
  load_job "$LABEL" "$SCEN" runlog "$BATS_TEST_TMPDIR" 100
  ctl kick "$LABEL"
  lab_poll 10 file_nonempty "$log"
  run ctl list "$LABEL"
  list_field 2 0
  run ctl kill TERM "$LABEL"
  [ "$status" -eq 0 ]
  lab_poll 10 printed 'last terminating signal = Terminated: 15'
  run ctl list "$LABEL"
  list_field 1 -
  list_field 2 -15
}

@test "StartCalendarInterval is registered as a launch event and does not start the job at load" {
  live_gate || return 0
  local minute now
  now=$(date +%M)
  minute=$(((${now#0} + 30) % 60))
  load_job -c "Minute=$minute" "$LABEL" "$SCEN" runlog "$BATS_TEST_TMPDIR" 1
  run ctl print "$LABEL"
  [ "$status" -eq 0 ]
  has_line '			stream = com.apple.launchd.calendarinterval'
  has_line "				\"Minute\" => $minute"
  has_line '	runs = 0'
  [ ! -e "$BATS_TEST_TMPDIR/runs.log" ]
}
