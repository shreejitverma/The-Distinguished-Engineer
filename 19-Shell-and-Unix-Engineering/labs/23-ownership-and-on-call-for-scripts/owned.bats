#!/usr/bin/env bats
# shellcheck disable=SC2312 # std_header feeds mk_script and cannot fail; every test then compares exact values

setup() {
  load ../lib/lab
  OWNED=$BATS_TEST_DIRNAME/owned.sh
  BIN=$BATS_TEST_TMPDIR/bin
  STATE=$BATS_TEST_TMPDIR/state
  REG=$BATS_TEST_TMPDIR/registry.txt
  mkdir -p "$BIN" "$STATE"
  printf '%s\n' \
    '# team status page-target ticket-target' \
    '_fallback active platform-oncall platform-queue' \
    'payments active payments-oncall payments-queue' \
    'legacy disbanded - -' >"$REG"
  # A fixed clock makes every timestamp, age, and freshness comparison exact.
  export OWNED_NOW=1700000000
}

# std_header: the header of a well-formed script (page after 2 consecutive failures).
std_header() {
  printf '%s\n' \
    '# owner: payments' \
    '# severity: page' \
    '# runbook: https://runbooks.example.com/ledger-export' \
    '# max-age: 90000' \
    '# page-after: 2' \
    '# review-by: 2027-06-30'
}

# mk_script NAME BODY: write an executable script; its header lines come from standard input.
mk_script() {
  {
    printf '#!/bin/sh\n'
    cat
    printf '\n%s\n' "$2"
  } >"$BIN/$1"
  chmod +x "$BIN/$1"
}

# has_line TEXT: succeed if some line of $output equals TEXT exactly.
has_line() {
  local want=$1 line
  for line in "${lines[@]}"; do
    if [ "$line" = "$want" ]; then
      return 0
    fi
  done
  printf 'missing line: %s\n--- output ---\n%s\n' "$want" "$output" >&2
  return 1
}

last_line() {
  printf '%s\n' "${lines[$((${#lines[@]} - 1))]}"
}

run_owned() {
  run_lab "$OWNED" run --registry "$REG" --state "$STATE" "$@"
}

alert_lines() {
  if [ -e "$STATE/alerts.log" ]; then
    wc -l <"$STATE/alerts.log" | tr -d ' '
  else
    printf '0\n'
  fi
}

# ---------------------------------------------------------------- show

@test "show prints the parsed header as key=value lines" {
  std_header | mk_script ledger.sh 'exit 0'
  run_lab "$OWNED" show "$BIN/ledger.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "owner=payments
severity=page
runbook=https://runbooks.example.com/ledger-export
max-age=90000
page-after=2
review-by=2027-06-30" ]
}

@test "show reads only the block after the shebang, so a later owner line is not part of the header" {
  std_header | mk_script ledger.sh '# owner: attacker'
  run_lab "$OWNED" show "$BIN/ledger.sh"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | grep -c '^owner=')" -eq 1 ]
  has_line 'owner=payments'
}

@test "show exits 1 for a script without an ownership header" {
  printf '#!/bin/sh\n# Nightly export. Ask Dana: she wrote it.\n\nexit 0\n' >"$BIN/orphan.sh"
  run_lab "$OWNED" show "$BIN/orphan.sh"
  [ "$status" -eq 1 ]
  [[ $output == *"no ownership header"* ]]
}

# ---------------------------------------------------------------- lint

@test "lint accepts a complete header and says so explicitly" {
  std_header | mk_script ledger.sh 'exit 0'
  run_lab "$OWNED" lint --registry "$REG" --today 2026-11-29 "$BIN/ledger.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "lint: files=1 findings=0" ]
}

@test "lint names every missing required key" {
  printf '%s\n' '# owner: payments' | mk_script ledger.sh 'exit 0'
  run_lab "$OWNED" lint --registry "$REG" --today 2026-11-29 "$BIN/ledger.sh"
  [ "$status" -eq 1 ]
  has_line "$BIN/ledger.sh: missing-key: severity is absent or empty"
  has_line "$BIN/ledger.sh: missing-key: runbook is absent or empty"
  has_line "$BIN/ledger.sh: missing-key: max-age is absent or empty"
  has_line "$BIN/ledger.sh: missing-key: review-by is absent or empty"
  has_line "lint: files=1 findings=4"
}

@test "lint catches a misspelled key instead of silently dropping the owner" {
  printf '%s\n' \
    '# owener: payments' \
    '# severity: page' \
    '# runbook: https://runbooks.example.com/ledger-export' \
    '# max-age: 90000' \
    '# review-by: 2027-06-30' | mk_script ledger.sh 'exit 0'
  run_lab "$OWNED" lint --registry "$REG" --today 2026-11-29 "$BIN/ledger.sh"
  [ "$status" -eq 1 ]
  has_line "$BIN/ledger.sh: unknown-key: owener is not a recognised key"
  has_line "$BIN/ledger.sh: missing-key: owner is absent or empty"
  has_line "lint: files=1 findings=2"
}

@test "lint rejects a key that appears twice" {
  {
    std_header
    printf '%s\n' '# owner: legacy'
  } | mk_script ledger.sh 'exit 0'
  run_lab "$OWNED" lint --registry "$REG" --today 2026-11-29 "$BIN/ledger.sh"
  [ "$status" -eq 1 ]
  has_line "$BIN/ledger.sh: duplicate-key: owner appears more than once"
  has_line "lint: files=1 findings=1"
}

@test "lint rejects malformed values for severity, runbook, max-age, page-after and review-by" {
  printf '%s\n' \
    '# owner: payments' \
    '# severity: urgent' \
    '# runbook: http://runbooks.example.com/x' \
    '# max-age: 1h' \
    '# page-after: 0' \
    '# review-by: 2026-13-01' | mk_script ledger.sh 'exit 0'
  run_lab "$OWNED" lint --registry "$REG" --today 2026-11-29 "$BIN/ledger.sh"
  [ "$status" -eq 1 ]
  has_line "$BIN/ledger.sh: bad-value: severity must be page or ticket, got urgent"
  has_line "$BIN/ledger.sh: bad-value: runbook must be an https:// URL, got http://runbooks.example.com/x"
  has_line "$BIN/ledger.sh: bad-value: max-age must be a positive integer number of seconds, got 1h"
  has_line "$BIN/ledger.sh: bad-value: page-after must be a positive integer, got 0"
  has_line "$BIN/ledger.sh: bad-value: review-by must be a date YYYY-MM-DD, got 2026-13-01"
  has_line "lint: files=1 findings=5"
}

@test "lint rejects a runbook containing whitespace" {
  printf '%s\n' \
    '# owner: payments' \
    '# severity: page' \
    '# runbook: https://runbooks.example.com/ledger export' \
    '# max-age: 90000' \
    '# review-by: 2027-06-30' | mk_script ledger.sh 'exit 0'
  run_lab "$OWNED" lint --registry "$REG" --today 2026-11-29 "$BIN/ledger.sh"
  [ "$status" -eq 1 ]
  has_line "$BIN/ledger.sh: bad-value: runbook must not contain whitespace"
}

@test "lint reports an owner the registry does not know, a disbanded owner, and a malformed id" {
  local id
  for id in ghost legacy Payments; do
    {
      printf '%s\n' "# owner: $id"
      std_header | tail -n +2
    } | mk_script "$id.sh" 'exit 0'
  done
  run_lab "$OWNED" lint --registry "$REG" --today 2026-11-29 "$BIN/ghost.sh" "$BIN/legacy.sh" "$BIN/Payments.sh"
  [ "$status" -eq 1 ]
  has_line "$BIN/ghost.sh: unknown-owner: ghost has no row in the registry"
  has_line "$BIN/legacy.sh: inactive-owner: legacy is disbanded in the registry"
  has_line "$BIN/Payments.sh: bad-value: owner must be a lowercase id of letters, digits, _ and -, starting with a letter or digit"
  has_line "lint: files=3 findings=3"
}

@test "lint treats review-by as valid through the day itself and expired the day after" {
  std_header | sed 's/^# review-by: .*/# review-by: 2026-11-29/' | mk_script ledger.sh 'exit 0'
  run_lab "$OWNED" lint --registry "$REG" --today 2026-11-29 "$BIN/ledger.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "lint: files=1 findings=0" ]
  run_lab "$OWNED" lint --registry "$REG" --today 2026-11-30 "$BIN/ledger.sh"
  [ "$status" -eq 1 ]
  has_line "$BIN/ledger.sh: expired-review: review-by 2026-11-29 is before 2026-11-30; the owner must re-attest"
}

@test "lint compares dates with the real clock when --today is omitted" {
  std_header | sed 's/^# review-by: .*/# review-by: 9999-12-31/' | mk_script future.sh 'exit 0'
  std_header | sed 's/^# review-by: .*/# review-by: 2000-01-01/' | mk_script past.sh 'exit 0'
  run_lab "$OWNED" lint --registry "$REG" "$BIN/future.sh"
  [ "$status" -eq 0 ]
  run_lab "$OWNED" lint --registry "$REG" "$BIN/past.sh"
  [ "$status" -eq 1 ]
  [[ $output == *"expired-review: review-by 2000-01-01 is before "* ]]
}

@test "lint parses a CRLF file correctly and reports the line endings as the only problem" {
  printf '#!/bin/sh\r\n# owner: payments\r\n# severity: page\r\n# runbook: https://runbooks.example.com/ledger-export\r\n# max-age: 90000\r\n# review-by: 2027-06-30\r\n\r\nexit 0\r\n' >"$BIN/dos.sh"
  chmod +x "$BIN/dos.sh"
  run_lab "$OWNED" lint --registry "$REG" --today 2026-11-29 "$BIN/dos.sh"
  [ "$status" -eq 1 ]
  [[ $output == *"$BIN/dos.sh: crlf: "* ]]
  has_line "lint: files=1 findings=1"
}

@test "lint reports a script with no header once and does not pile on missing-key noise" {
  printf '#!/bin/sh\n# Nightly export.\n\nexit 0\n' >"$BIN/orphan.sh"
  run_lab "$OWNED" lint --registry "$REG" --today 2026-11-29 "$BIN/orphan.sh"
  [ "$status" -eq 1 ]
  has_line "$BIN/orphan.sh: no-header: no '# key: value' lines directly after the shebang"
  has_line "lint: files=1 findings=1"
}

@test "lint checks the registry itself: a missing _fallback row and a malformed row" {
  printf '%s\n' 'payments active payments-oncall payments-queue' 'broken active only-three' 'odd paused p q' >"$BATS_TEST_TMPDIR/bad-registry.txt"
  std_header | mk_script ledger.sh 'exit 0'
  run_lab "$OWNED" lint --registry "$BATS_TEST_TMPDIR/bad-registry.txt" --today 2026-11-29 "$BIN/ledger.sh"
  [ "$status" -eq 1 ]
  has_line "$BATS_TEST_TMPDIR/bad-registry.txt: bad-row: line 2 needs exactly 4 fields: team status page-target ticket-target"
  has_line "$BATS_TEST_TMPDIR/bad-registry.txt: bad-row: line 3 status must be active or disbanded, got paused"
  has_line "$BATS_TEST_TMPDIR/bad-registry.txt: no-fallback: no usable active _fallback row, so an alert for an unowned script has nowhere to go"
  has_line "lint: files=1 findings=3"
}

@test "lint exits 2 for a missing registry option or a malformed --today" {
  std_header | mk_script ledger.sh 'exit 0'
  run_lab "$OWNED" lint "$BIN/ledger.sh"
  [ "$status" -eq 2 ]
  run_lab "$OWNED" lint --registry "$REG" --today yesterday "$BIN/ledger.sh"
  [ "$status" -eq 2 ]
}

# ---------------------------------------------------------------- run: outcomes and alerts

@test "a successful run is silent, stamps last_success, keeps the output in the log, and releases the lock" {
  std_header | mk_script ledger.sh 'echo exported 42 rows'
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(cat "$STATE/ledger.sh.last_success")" = 1700000000 ]
  [ "$(cat "$STATE/ledger.sh.log")" = "exported 42 rows" ]
  [ ! -e "$STATE/alerts.log" ]
  [ ! -e "$STATE/ledger.sh.lock" ]
}

@test "a successful run replaces the prior success stamp with an epoch from the real clock" {
  local before after stamp
  unset OWNED_NOW
  std_header | mk_script ledger.sh 'exit 0'
  printf '1\n' >"$STATE/ledger.sh.last_success"
  before=$(date +%s)
  run_owned "$BIN/ledger.sh"
  after=$(date +%s)
  [ "$status" -eq 0 ]
  stamp=$(cat "$STATE/ledger.sh.last_success")
  [ "$stamp" -gt 1 ]
  [ "$stamp" -ge "$before" ]
  [ "$stamp" -le "$after" ]
}

@test "the script's own arguments are passed through" {
  std_header | mk_script ledger.sh 'printf "%s|" "$@"'
  run_owned "$BIN/ledger.sh" 'a b' c
  [ "$status" -eq 0 ]
  [ "$(cat "$STATE/ledger.sh.log")" = "a b|c|" ]
}

@test "a failure below page-after is counted and reported on stderr but not paged" {
  std_header | mk_script ledger.sh 'echo boom; exit 3'
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 3 ]
  [[ $output == *"owned: ledger.sh failed (status=3 class=failed failures=1 owner=payments route=payments-oncall) log=$STATE/ledger.sh.log"* ]]
  [ "$(cat "$STATE/ledger.sh.failures")" = 1 ]
  [ "$(cat "$STATE/ledger.sh.log")" = boom ]
  [ ! -e "$STATE/alerts.log" ]
}

@test "the alert lifecycle: page at the threshold, no repeat while it persists, resolved on recovery, counter reset" {
  std_header | mk_script ledger.sh 'exit 3'
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 3 ]
  [ "$(alert_lines)" -eq 0 ]
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 3 ]
  [ "$(alert_lines)" -eq 1 ]
  [ "$(cat "$STATE/alerts.log")" = "ts=1700000000 event=PAGE script=ledger.sh owner=payments route=payments-oncall class=failed status=3 failures=2 reason=- runbook=https://runbooks.example.com/ledger-export log=$STATE/ledger.sh.log" ]
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 3 ]
  [ "$(alert_lines)" -eq 1 ]
  [ "$(cat "$STATE/ledger.sh.failures")" = 3 ]
  std_header | mk_script ledger.sh 'exit 0'
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 0 ]
  [ "$(alert_lines)" -eq 2 ]
  [ "$(tail -n 1 "$STATE/alerts.log")" = "ts=1700000000 event=RESOLVED script=ledger.sh owner=payments route=payments-oncall class=ok status=0" ]
  [ ! -e "$STATE/ledger.sh.alerted" ]
  [ ! -e "$STATE/ledger.sh.failures" ]
  std_header | mk_script ledger.sh 'exit 3'
  run_owned "$BIN/ledger.sh"
  [ "$(cat "$STATE/ledger.sh.failures")" = 1 ]
  [ "$(alert_lines)" -eq 2 ]
}

@test "severity ticket routes to the ticket queue as a TICKET event" {
  std_header | sed 's/^# severity: .*/# severity: ticket/; s/^# page-after: .*/# page-after: 1/' | mk_script ledger.sh 'exit 4'
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 4 ]
  [ "$(cat "$STATE/alerts.log")" = "ts=1700000000 event=TICKET script=ledger.sh owner=payments route=payments-queue class=failed status=4 failures=1 reason=- runbook=https://runbooks.example.com/ledger-export log=$STATE/ledger.sh.log" ]
}

@test "an unusable page-after defaults to 1, so the failure is loud rather than silent" {
  std_header | sed 's/^# page-after: .*/# page-after: soon/' | mk_script ledger.sh 'exit 3'
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 3 ]
  [ "$(alert_lines)" -eq 1 ]
}

@test "a script with a missing, unknown, or disbanded owner still runs and its failure goes to the fallback" {
  local case_ owner_line reason owner
  for case_ in 'none|-|no-owner' 'ghost|ghost|unknown-owner' 'legacy|legacy|inactive-owner'; do
    owner_line=${case_%%|*}
    rest=${case_#*|}
    owner=${rest%%|*}
    reason=${rest#*|}
    rm -f "$STATE/alerts.log" "$STATE"/*.alerted "$STATE"/*.failures "$BIN/marker"
    {
      if [ "$owner_line" != none ]; then
        printf '%s\n' "# owner: $owner_line"
      fi
      std_header | tail -n +2 | grep -v '^# page-after:'
    } | mk_script job.sh 'touch "'"$BIN"'/marker"; exit 3'
    run_owned "$BIN/job.sh"
    [ "$status" -eq 3 ]
    [ -e "$BIN/marker" ]
    [ "$(cat "$STATE/alerts.log")" = "ts=1700000000 event=PAGE script=job.sh owner=$owner route=platform-oncall class=failed status=3 failures=1 reason=$reason runbook=https://runbooks.example.com/ledger-export log=$STATE/job.sh.log" ]
  done
}

@test "a script that is not executable is not run, exits 126, and is paged as cannot-exec" {
  std_header | mk_script ledger.sh 'touch "'"$BIN"'/marker"'
  chmod -x "$BIN/ledger.sh"
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 126 ]
  [ ! -e "$BIN/marker" ]
  [[ $(cat "$STATE/alerts.log") == *" class=cannot-exec status=126 failures=1 "* ]]
}

@test "a missing, inactive or incomplete fallback refuses to run anything" {
  local fallback
  std_header | mk_script ledger.sh 'touch "'"$BIN"'/marker"'
  for fallback in '' '_fallback disbanded - -' '_fallback active - platform-queue' '_fallback active platform-oncall'; do
    printf '%s\n' 'payments active payments-oncall payments-queue' "$fallback" >"$REG"
    run_owned "$BIN/ledger.sh"
    [ "$status" -eq 125 ]
    [ ! -e "$BIN/marker" ]
    [ "$output" = "owned: registry has no usable active _fallback row, so an unowned failure could not be routed" ]
  done
}

@test "an incomplete active owner routes to the staffed fallback" {
  printf '%s\n' '_fallback active platform-oncall platform-queue' 'payments active payments-oncall -' >"$REG"
  std_header | sed 's/^# page-after: .*/# page-after: 1/' | mk_script ledger.sh 'exit 3'
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 3 ]
  [ "$(cat "$STATE/alerts.log")" = "ts=1700000000 event=PAGE script=ledger.sh owner=payments route=platform-oncall class=failed status=3 failures=1 reason=invalid-owner-route runbook=https://runbooks.example.com/ledger-export log=$STATE/ledger.sh.log" ]
}

@test "a script killed by a signal exits 137 whatever the shell reports, and is classed as signal" {
  std_header | sed 's/^# page-after: .*/# page-after: 1/' | mk_script ledger.sh 'kill -9 $$'
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 137 ]
  [[ $(cat "$STATE/alerts.log") == *" class=signal status=137 failures=1 "* ]]
}

@test "the shell reports a signal death as 128+N, 256+N or 384+N; this is why owned.sh normalises" {
  run_lab_c '{ /bin/sh -c "kill -9 \$\$"; } 2>/dev/null; echo $?'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | posh | mksh) [ "$(last_line)" = 137 ] ;;
    ksh93) [ "$(last_line)" = 265 ] ;;
    yash) [ "$(last_line)" = 393 ] ;;
    *) false ;;
  esac
}

@test "a failure counter that holds a leading-zero number does not abort the wrapper" {
  std_header | sed 's/^# page-after: .*/# page-after: 99/' | mk_script ledger.sh 'exit 3'
  printf '08\n' >"$STATE/ledger.sh.failures"
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 3 ]
  [ "$(cat "$STATE/ledger.sh.failures")" = 9 ]
}

@test "the script runs with standard input from /dev/null so it cannot block on a prompt" {
  std_header | mk_script ledger.sh 'cat'
  printf 'would-be-consumed\n' >"$BATS_TEST_TMPDIR/stdin"
  run_owned "$BIN/ledger.sh" <"$BATS_TEST_TMPDIR/stdin"
  [ "$status" -eq 0 ]
  [ ! -s "$STATE/ledger.sh.log" ]
}

@test "a bare script name runs the file in the current directory, never one found on PATH" {
  mkdir -p "$BATS_TEST_TMPDIR/here" "$BATS_TEST_TMPDIR/elsewhere"
  std_header | mk_script job.sh 'touch "'"$BATS_TEST_TMPDIR"'/wrong"'
  mv "$BIN/job.sh" "$BATS_TEST_TMPDIR/elsewhere/job.sh"
  std_header | mk_script job.sh 'touch "'"$BATS_TEST_TMPDIR"'/right"'
  mv "$BIN/job.sh" "$BATS_TEST_TMPDIR/here/job.sh"
  export PATH="$BATS_TEST_TMPDIR/elsewhere:$PATH"
  cd "$BATS_TEST_TMPDIR/here"
  run_owned job.sh
  [ "$status" -eq 0 ]
  [ -e "$BATS_TEST_TMPDIR/right" ]
  [ ! -e "$BATS_TEST_TMPDIR/wrong" ]
}

@test "--name keeps two scripts with the same basename apart, and unsafe characters become underscores" {
  mkdir -p "$BATS_TEST_TMPDIR/a" "$BATS_TEST_TMPDIR/b"
  std_header | mk_script job.sh 'exit 0'
  cp "$BIN/job.sh" "$BATS_TEST_TMPDIR/a/job.sh"
  cp "$BIN/job.sh" "$BATS_TEST_TMPDIR/b/job.sh"
  run_owned --name alpha "$BATS_TEST_TMPDIR/a/job.sh"
  [ "$status" -eq 0 ]
  run_owned --name 'beta  job?!' "$BATS_TEST_TMPDIR/b/job.sh"
  [ "$status" -eq 0 ]
  [ -e "$STATE/alpha.last_success" ]
  [ -e "$STATE/beta__job__.last_success" ]
  [ ! -e "$STATE/job.sh.last_success" ]
}

@test "a start stamp write failure refuses the run and releases the lock" {
  std_header | mk_script ledger.sh 'touch "'"$BIN"'/marker"'
  mkdir "$STATE/ledger.sh.last_start"
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 125 ]
  has_line 'owned: cannot record the start stamp'
  [ ! -e "$BIN/marker" ]
  [ ! -e "$STATE/ledger.sh.lock" ]
}

@test "when the alert cannot be spooled the wrapper says so loudly and exits 125, not with the script's status" {
  std_header | sed 's/^# page-after: .*/# page-after: 1/' | mk_script ledger.sh 'exit 3'
  mkdir "$STATE/alerts.log"
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 125 ]
  [[ $output == *"the alert was NOT delivered"* ]]
  [[ $output == *"the script exited 3 but its alert could not be spooled"* ]]
}

@test "an unreadable registry or a missing state directory is a wrapper error, not a silent run" {
  std_header | mk_script ledger.sh 'touch "'"$BIN"'/marker"'
  run_lab "$OWNED" run --registry "$BATS_TEST_TMPDIR/nope.txt" --state "$STATE" "$BIN/ledger.sh"
  [ "$status" -eq 125 ]
  run_lab "$OWNED" run --registry "$REG" --state "$BATS_TEST_TMPDIR/nodir" "$BIN/ledger.sh"
  [ "$status" -eq 125 ]
  [ ! -e "$BIN/marker" ]
}

# ---------------------------------------------------------------- run: overlap and stuck locks

@test "a fresh lock means a slow run: skip quietly with 125, do not run, do not page" {
  std_header | mk_script ledger.sh 'touch "'"$BIN"'/marker"'
  mkdir "$STATE/ledger.sh.lock"
  printf '%s\n' $((OWNED_NOW - 90000)) >"$STATE/ledger.sh.lock/started"
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 125 ]
  [ ! -e "$BIN/marker" ]
  [ ! -e "$STATE/alerts.log" ]
  [[ $output == *"previous run still active, skipping this one"* ]]
  [ -d "$STATE/ledger.sh.lock" ]
}

@test "a lock older than max-age means a stuck run: page once as stuck-lock, never steal the lock" {
  std_header | mk_script ledger.sh 'touch "'"$BIN"'/marker"'
  mkdir "$STATE/ledger.sh.lock"
  printf '%s\n' $((OWNED_NOW - 90001)) >"$STATE/ledger.sh.lock/started"
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 125 ]
  [ ! -e "$BIN/marker" ]
  [ "$(cat "$STATE/alerts.log")" = "ts=1700000000 event=PAGE script=ledger.sh owner=payments route=payments-oncall class=stuck-lock status=125 failures=1 reason=- runbook=https://runbooks.example.com/ledger-export log=$STATE/ledger.sh.log" ]
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 125 ]
  [ "$(alert_lines)" -eq 1 ]
  [ -d "$STATE/ledger.sh.lock" ]
}

@test "a lock without a readable start time and a header without max-age cannot be judged, so it pages" {
  printf '%s\n' '# owner: payments' | mk_script ledger.sh 'exit 0'
  mkdir "$STATE/ledger.sh.lock"
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 125 ]
  [[ $output == *"max-age is unusable"* ]]
  [[ $(cat "$STATE/alerts.log") == *" class=stuck-lock status=125 "* ]]
}

@test "a lock path that is a regular file is a wrapper error, not an overlap" {
  std_header | mk_script ledger.sh 'touch "'"$BIN"'/marker"'
  : >"$STATE/ledger.sh.lock"
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 125 ]
  [ ! -e "$BIN/marker" ]
  [[ $output == *"exists and is not a directory"* ]]
}

@test "the lock is released after a failing run as well" {
  std_header | mk_script ledger.sh 'exit 3'
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 3 ]
  [ ! -e "$STATE/ledger.sh.lock" ]
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 3 ]
}

# ---------------------------------------------------------------- check (dead-man's switch)

@test "check reports NEVER when no run has ever succeeded" {
  std_header | mk_script ledger.sh 'exit 0'
  run_lab "$OWNED" check --state "$STATE" --now 1700000000 "$BIN/ledger.sh"
  [ "$status" -eq 1 ]
  [ "$output" = "NEVER script=ledger.sh owner=payments max-age=90000" ]
}

@test "check is OK up to and including max-age and STALE one second later" {
  std_header | mk_script ledger.sh 'exit 0'
  printf '%s\n' 1700000000 >"$STATE/ledger.sh.last_success"
  run_lab "$OWNED" check --state "$STATE" --now 1700090000 "$BIN/ledger.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "OK script=ledger.sh owner=payments age=90000 max-age=90000" ]
  run_lab "$OWNED" check --state "$STATE" --now 1700090001 "$BIN/ledger.sh"
  [ "$status" -eq 1 ]
  [ "$output" = "STALE script=ledger.sh owner=payments age=90001 max-age=90000" ]
}

@test "check refuses a success stamp from the future instead of calling it fresh" {
  std_header | mk_script ledger.sh 'exit 0'
  printf '%s\n' 1700000500 >"$STATE/ledger.sh.last_success"
  run_lab "$OWNED" check --state "$STATE" --now 1700000000 "$BIN/ledger.sh"
  [ "$status" -eq 1 ]
  [ "$output" = "SKEW script=ledger.sh owner=payments last-success=1700000500 now=1700000000" ]
}

@test "run and check agree: a success makes check OK, and the stamp ages into STALE" {
  std_header | mk_script ledger.sh 'exit 0'
  run_owned "$BIN/ledger.sh"
  [ "$status" -eq 0 ]
  run_lab "$OWNED" check --state "$STATE" --now 1700003600 "$BIN/ledger.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "OK script=ledger.sh owner=payments age=3600 max-age=90000" ]
  run_lab "$OWNED" check --state "$STATE" --now 1700100000 "$BIN/ledger.sh"
  [ "$status" -eq 1 ]
  [[ $output == "STALE "* ]]
}

@test "check cannot judge freshness without a numeric max-age, and says so" {
  printf '%s\n' '# owner: payments' | mk_script ledger.sh 'exit 0'
  run_lab "$OWNED" check --state "$STATE" --now 1700000000 "$BIN/ledger.sh"
  [ "$status" -eq 125 ]
  [[ $output == *"max-age is missing or not a number"* ]]
}

# ---------------------------------------------------------------- environment hardening

@test "an IFS inherited from the environment does not change how the registry is parsed" {
  std_header | mk_script ledger.sh 'exit 3'
  lab_shell_words
  run env IFS=: "${LAB_SHELL_WORDS[@]}" "$OWNED" run --registry "$REG" --state "$STATE" "$BIN/ledger.sh"
  [ "$status" -eq 3 ]
  [[ $output == *"owner=payments route=payments-oncall"* ]]
}

# ---------------------------------------------------------------- worked example

@test "the ownership worked example" {
  local expected attempt record
  std_header | mk_script ledger.sh 'echo "exporting"; exit 3'
  printf '%s\n' \
    '#!/bin/sh' '# owener: payments' '# severity: urgent' '# runbook: http://wiki/ledger' \
    '# max-age: 1h' '# review-by: 2026-01-01' 'exit 0' >"$BIN/sloppy.sh"
  cd "$BATS_TEST_TMPDIR"
  cp "$BIN/ledger.sh" "$BIN/sloppy.sh" .

  run_lab "$OWNED" lint --registry registry.txt --today 2026-11-29 ledger.sh sloppy.sh
  [ "$status" -eq 1 ]
  expected=$(
    cat <<'EOF'
sloppy.sh: unknown-key: owener is not a recognised key
sloppy.sh: missing-key: owner is absent or empty
sloppy.sh: bad-value: severity must be page or ticket, got urgent
sloppy.sh: bad-value: runbook must be an https:// URL, got http://wiki/ledger
sloppy.sh: bad-value: max-age must be a positive integer number of seconds, got 1h
sloppy.sh: expired-review: review-by 2026-01-01 is before 2026-11-29; the owner must re-attest
lint: files=2 findings=6
EOF
  )
  [ "$output" = "$expected" ]
  printf '%s\n' '$ sh owned.sh lint --registry registry.txt --today 2026-11-29 ledger.sh sloppy.sh' "$output"

  printf '%s\n' '$ for i in 1 2 3; do sh owned.sh run --registry registry.txt --state state ledger.sh; echo "rc=$?"; done'
  for attempt in 1 2 3; do
    run_lab "$OWNED" run --registry registry.txt --state state ledger.sh
    [ "$status" -eq 3 ]
    [ "$output" = "owned: ledger.sh failed (status=3 class=failed failures=$attempt owner=payments route=payments-oncall) log=state/ledger.sh.log" ]
    printf '%s\n' "$output" "rc=$status"
  done
  record=$(cat state/alerts.log)
  [ "$record" = 'ts=1700000000 event=PAGE script=ledger.sh owner=payments route=payments-oncall class=failed status=3 failures=2 reason=- runbook=https://runbooks.example.com/ledger-export log=state/ledger.sh.log' ]
  printf '%s\n' '$ cat state/alerts.log' "$record"

  std_header | mk_script ledger.sh 'exit 0'
  cp "$BIN/ledger.sh" ledger.sh
  run_lab "$OWNED" run --registry registry.txt --state state ledger.sh
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  expected='ts=1700000000 event=RESOLVED script=ledger.sh owner=payments route=payments-oncall class=ok status=0'
  [ "$(cat state/alerts.log)" = "$record"$'\n'"$expected" ]
  tail -n 1 state/alerts.log
  run_lab "$OWNED" check --state state --now 1700003600 ledger.sh
  [ "$status" -eq 0 ]
  [ "$output" = 'OK script=ledger.sh owner=payments age=3600 max-age=90000' ]
  printf '%s\n' '$ sh owned.sh check --state state --now 1700003600 ledger.sh' "$output"
  run_lab "$OWNED" check --state state --now 1700090001 ledger.sh
  [ "$status" -eq 1 ]
  [ "$output" = 'STALE script=ledger.sh owner=payments age=90001 max-age=90000' ]
  printf '%s\n' '$ sh owned.sh check --state state --now 1700090001 ledger.sh' "$output"
}
