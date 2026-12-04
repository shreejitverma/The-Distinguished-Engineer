#!/usr/bin/env bats
# shellcheck disable=SC2016 # the literal $ in single quotes is the subject of these tests
# Tests for the probe and init-container labs: a model of the kubelet threshold logic, a port of its
# $(VAR) expansion, exec-probe argv semantics, a liveness/readiness script, and an idempotent init step.

setup() {
  load ../lib/lab
  LAB="$BATS_TEST_DIRNAME"
  STATE="$BATS_TEST_TMPDIR/state"
  mkdir -p "$STATE"
}

# last_line: print the last line of $output (bash 3.2 has no negative array index).
last_line() {
  printf '%s\n' "${lines[${#lines[@]} - 1]}"
}

# ---- probe-sim.sh: thresholds, consecutive runs, and the hold rule ----

@test "a readiness probe stays failed until successThreshold consecutive successes" {
  run_lab "$LAB/probe-sim.sh" readiness 2 3 SS
  [ "$status" -eq 0 ]
  expected=$(printf '%s\n' \
    'kind=readiness success_threshold=2 failure_threshold=3 initial=failure' \
    '1 S run=1 below-threshold' \
    '2 S run=2 committed=success' \
    'published=success held=no last_commit=2')
  [ "$output" = "$expected" ]
}

@test "a liveness probe commits failure on the failureThreshold-th consecutive failure and then holds" {
  run_lab "$LAB/probe-sim.sh" liveness 1 3 SFFFSS
  [ "$status" -eq 0 ]
  expected=$(printf '%s\n' \
    'kind=liveness success_threshold=1 failure_threshold=3 initial=success' \
    '1 S run=1 committed=success' \
    '2 F run=1 below-threshold' \
    '3 F run=2 below-threshold' \
    '4 F run=3 committed=failure' \
    '5 S held' \
    '6 S held' \
    'published=failure held=yes last_commit=4')
  [ "$output" = "$expected" ]
}

@test "failures that are not consecutive never reach failureThreshold" {
  run_lab "$LAB/probe-sim.sh" liveness 1 3 FFSFFSFF
  [ "$status" -eq 0 ]
  expected=$(printf '%s\n' \
    'kind=liveness success_threshold=1 failure_threshold=3 initial=success' \
    '1 F run=1 below-threshold' \
    '2 F run=2 below-threshold' \
    '3 S run=1 committed=success' \
    '4 F run=1 below-threshold' \
    '5 F run=2 below-threshold' \
    '6 S run=1 committed=success' \
    '7 F run=1 below-threshold' \
    '8 F run=2 below-threshold' \
    'published=success held=no last_commit=6')
  [ "$output" = "$expected" ]
}

@test "a readiness probe keeps running after it commits failure and can recover" {
  run_lab "$LAB/probe-sim.sh" readiness 1 3 FFFSF
  [ "$status" -eq 0 ]
  expected=$(printf '%s\n' \
    'kind=readiness success_threshold=1 failure_threshold=3 initial=failure' \
    '1 F run=1 below-threshold' \
    '2 F run=2 below-threshold' \
    '3 F run=3 committed=failure' \
    '4 S run=1 committed=success' \
    '5 F run=1 below-threshold' \
    'published=success held=no last_commit=4')
  [ "$output" = "$expected" ]
}

@test "a startup probe holds after its first committed result, even a success" {
  run_lab "$LAB/probe-sim.sh" startup 1 3 SSS
  [ "$status" -eq 0 ]
  expected=$(printf '%s\n' \
    'kind=startup success_threshold=1 failure_threshold=3 initial=unknown' \
    '1 S run=1 committed=success' \
    '2 S held' \
    '3 S held' \
    'published=success held=yes last_commit=1')
  [ "$output" = "$expected" ]
}

@test "a startup probe that exhausts failureThreshold commits failure and holds" {
  run_lab "$LAB/probe-sim.sh" startup 1 2 FFF
  [ "$status" -eq 0 ]
  actual_last_line=$(last_line)
  [ "$actual_last_line" = 'published=failure held=yes last_commit=2' ]
}

@test "probe-sim rejects an unknown kind and a malformed result letter with status 2" {
  run_lab "$LAB/probe-sim.sh" readyness 1 3 S
  [ "$status" -eq 2 ]
  run_lab "$LAB/probe-sim.sh" startup 1 3 SX
  [ "$status" -eq 2 ]
}

@test "a probe error neither advances nor resets the failure run" {
  run_lab "$LAB/probe-sim.sh" liveness 1 3 FEFF
  [ "$status" -eq 0 ]
  expected=$(printf '%s\n' \
    'kind=liveness success_threshold=1 failure_threshold=3 initial=success' \
    '1 F run=1 below-threshold' \
    '2 E discarded' \
    '3 F run=2 below-threshold' \
    '4 F run=3 committed=failure' \
    'published=failure held=yes last_commit=4')
  [ "$output" = "$expected" ]
}

# ---- kexpand.sh: the kubelet's $(VAR) expansion happens before any shell sees the command ----

@test "kexpand replaces bound references, keeps unbound ones, and turns a double dollar into one" {
  KX_FOO=bar KX_EMPTY='' run_lab "$LAB/kexpand.sh" 'a$(FOO)b' 'echo $$' 'echo $(MISSING)' 'echo $(cat /x)' '$$(FOO)' \
    '$FOO ${FOO}' 'cost$' 'x$(FOO' 'a$(EMPTY)b'
  [ "$status" -eq 0 ]
  expected=$(printf '%s\n' '<abarb>' '<echo $>' '<echo $(MISSING)>' '<echo $(cat /x)>' '<$(FOO)>' \
    '<$FOO ${FOO}>' '<cost$>' '<x$(FOO>' '<ab>')
  [ "$output" = "$expected" ]
}

@test "every installed awk gives the same kexpand output" {
  count=0
  awks=$(lab_awks)
  while IFS= read -r awk_cmd; do
    count=$((count + 1))
    AWK=$awk_cmd KX_FOO=bar run_lab "$LAB/kexpand.sh" 'a$(FOO)b' 'echo $$' 'echo $(MISSING)'
    [ "$status" -eq 0 ]
    expected=$(printf '%s\n' '<abarb>' '<echo $>' '<echo $(MISSING)>')
    [ "$output" = "$expected" ]
  done <<<"$awks"
  [ "$count" -ge 1 ]
}

@test "after expansion a probe's double dollar is a literal dollar, not the shell pid" {
  run_lab "$LAB/kexpand.sh" 'echo $$'
  [ "$status" -eq 0 ]
  expanded=${output#<}
  expanded=${expanded%>}
  [ "$expanded" = 'echo $' ]
  run_lab_c "$expanded"
  [ "$status" -eq 0 ]
  [ "$output" = '$' ]
  run_lab_c 'echo $$'
  [ "$status" -eq 0 ]
  case $output in
    '' | *[!0-9]*) false ;;
    *) true ;;
  esac
}

# ---- exec-probe.sh: argv, no shell ----

@test "exec-probe classifies a command by exit status" {
  run_lab "$LAB/exec-probe.sh" true
  [ "$status" -eq 0 ]
  [ "$output" = success ]
  run_lab "$LAB/exec-probe.sh" sh -c 'exit 3'
  [ "$status" -eq 0 ]
  [ "$output" = 'failure status=3' ]
}

@test "a command line passed as one word is looked up as a program name and is not found (127)" {
  run_lab "$LAB/exec-probe.sh" 'echo a && echo b'
  [ "$status" -eq 0 ]
  actual_last_line=$(last_line)
  [ "$actual_last_line" = 'failure status=127' ]
  if printf '%s\n' "$output" | grep -qx 'a'; then
    false
  fi
}

@test "naming a shell in the argv is how a probe gets pipes and lists" {
  run_lab "$LAB/exec-probe.sh" sh -c 'echo a && echo b | tr b c'
  [ "$status" -eq 0 ]
  expected=$(printf '%s\n' a c success)
  [ "$output" = "$expected" ]
}

# ---- health.sh: liveness checks only local progress, readiness also checks the dependency ----

@test "live fails with no heartbeat counter and passes while the counter advances" {
  run_lab "$LAB/health.sh" live "$STATE"
  [ "$status" -eq 1 ]
  [ "$output" = 'no heartbeat counter' ]
  printf '1\n' >"$STATE/counter"
  run_lab "$LAB/health.sh" live "$STATE"
  [ "$status" -eq 0 ]
  [ "$output" = 'heartbeat 1' ]
  printf '2\n' >"$STATE/counter"
  run_lab "$LAB/health.sh" live "$STATE"
  [ "$status" -eq 0 ]
  [ "$output" = 'heartbeat 2' ]
}

@test "live fails when the counter did not change since the previous probe" {
  printf '7\n' >"$STATE/counter"
  run_lab "$LAB/health.sh" live "$STATE"
  [ "$status" -eq 0 ]
  run_lab "$LAB/health.sh" live "$STATE"
  [ "$status" -eq 1 ]
  [ "$output" = 'heartbeat stalled at 7' ]
}

@test "live fails when it cannot record the heartbeat" {
  printf '1\n' >"$STATE/counter"
  mkdir "$STATE/seen"
  run_lab "$LAB/health.sh" live "$STATE"
  [ "$status" -eq 1 ]
  [ "$output" = 'cannot record heartbeat' ]
}

@test "ready needs the marker and a healthy dependency" {
  run_lab "$LAB/health.sh" ready "$STATE"
  [ "$status" -eq 1 ]
  [ "$output" = 'not marked ready' ]
  : >"$STATE/ready"
  run_lab "$LAB/health.sh" ready "$STATE"
  [ "$status" -eq 1 ]
  [ "$output" = 'dependency not ok: unknown' ]
  printf 'down\n' >"$STATE/dep"
  run_lab "$LAB/health.sh" ready "$STATE"
  [ "$status" -eq 1 ]
  [ "$output" = 'dependency not ok: down' ]
  printf 'ok\n' >"$STATE/dep"
  run_lab "$LAB/health.sh" ready "$STATE"
  [ "$status" -eq 0 ]
  [ "$output" = ready ]
}

@test "a dead dependency fails readiness but not liveness" {
  : >"$STATE/ready"
  printf 'down\n' >"$STATE/dep"
  printf '1\n' >"$STATE/counter"
  run_lab "$LAB/health.sh" ready "$STATE"
  [ "$status" -eq 1 ]
  run_lab "$LAB/health.sh" live "$STATE"
  [ "$status" -eq 0 ]
}

@test "health rejects an unknown probe name and a missing directory argument with status 2" {
  run_lab "$LAB/health.sh" healthy "$STATE"
  [ "$status" -eq 2 ]
  run_lab "$LAB/health.sh" live
  [ "$status" -eq 2 ]
}

# ---- init-render.sh: an init step that survives being killed and re-run ----

@test "init-render writes the config and leaves no temp file" {
  run_lab "$LAB/init-render.sh" "$STATE" db 5432
  [ "$status" -eq 0 ]
  actual=$(cat "$STATE/app.conf")
  expected=$(printf 'host=db\nport=5432')
  [ "$actual" = "$expected" ]
  [ ! -e "$STATE/.app.conf.tmp" ]
}

@test "init-render is idempotent: a second run with the same input leaves the same bytes" {
  run_lab "$LAB/init-render.sh" "$STATE" db 5432
  [ "$status" -eq 0 ]
  cp "$STATE/app.conf" "$BATS_TEST_TMPDIR/first"
  run_lab "$LAB/init-render.sh" "$STATE" db 5432
  [ "$status" -eq 0 ]
  cmp "$STATE/app.conf" "$BATS_TEST_TMPDIR/first"
}

@test "a kill between write and rename on the first run leaves no config for the app to read" {
  run_lab "$LAB/init-render.sh" "$STATE" db 5432 crash
  [ "$status" -eq 70 ]
  [ ! -e "$STATE/app.conf" ]
  [ -s "$STATE/.app.conf.tmp" ]
}

@test "a kill during an update leaves the previous config intact and a rerun recovers" {
  run_lab "$LAB/init-render.sh" "$STATE" db 5432
  [ "$status" -eq 0 ]
  run_lab "$LAB/init-render.sh" "$STATE" db2 6543 crash
  [ "$status" -eq 70 ]
  actual=$(cat "$STATE/app.conf")
  expected=$(printf 'host=db\nport=5432')
  [ "$actual" = "$expected" ]
  actual=$(cat "$STATE/.app.conf.tmp")
  expected=$(printf 'host=db2\nport=6543')
  [ "$actual" = "$expected" ]
  run_lab "$LAB/init-render.sh" "$STATE" db2 6543
  [ "$status" -eq 0 ]
  actual=$(cat "$STATE/app.conf")
  expected=$(printf 'host=db2\nport=6543')
  [ "$actual" = "$expected" ]
  [ ! -e "$STATE/.app.conf.tmp" ]
}

@test "init-render replaces the file by rename, so the config gets a new inode" {
  run_lab "$LAB/init-render.sh" "$STATE" db 5432
  [ "$status" -eq 0 ]
  before=$(ls -i "$STATE/app.conf")
  run_lab "$LAB/init-render.sh" "$STATE" db 5433
  [ "$status" -eq 0 ]
  after=$(ls -i "$STATE/app.conf")
  [ "${before%% *}" != "${after%% *}" ]
}

@test "init-render refuses a non-numeric port with status 64 and writes nothing" {
  run_lab "$LAB/init-render.sh" "$STATE" db 54x2
  [ "$status" -eq 64 ]
  [ ! -e "$STATE/app.conf" ]
  [ ! -e "$STATE/.app.conf.tmp" ]
}

# ---- the Kubernetes docs one-liner uses brace expansion, which is not in POSIX ----

@test "the init-container docs loop for i in {1..3} iterates once with a literal word in shells without brace ranges" {
  run_lab_c 'n=0; first=; for i in {1..3}; do if [ "$n" -eq 0 ]; then first=$i; fi; n=$((n + 1)); done; echo "$first $n"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | ksh93) [ "$output" = '1 3' ] ;;
    zsh-sh | dash | busybox | mksh | posh | yash) [ "$output" = '{1..3} 1' ] ;;
    *) false ;;
  esac
}

@test "the shell reports its own SIGTERM status for a signal-killed command" {
  lab_shell_words
  run_lab_c '"$@" -c '\''kill -s TERM "$$"'\''; printf "%s\n" "$?"' sh "${LAB_SHELL_WORDS[@]}"
  [ "$status" -eq 0 ]
  observed=$(last_line)
  case $(lab_shell_family) in
    ksh93) [ "$observed" = 271 ] ;;
    yash) [ "$observed" = 399 ] ;;
    bash | zsh | zsh-sh | dash | busybox | mksh | posh) [ "$observed" = 143 ] ;;
    *) false ;;
  esac
}
