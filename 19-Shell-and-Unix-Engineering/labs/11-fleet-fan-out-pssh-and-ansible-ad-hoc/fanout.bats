#!/usr/bin/env bats
# Tests for fanout.sh, fanout-one.sh and fake-ssh.sh: bounded fan-out, per-host verdicts, the
# ssh exit 255 trap, stdin handling, two-shell quoting, host-name safety, timeouts.
# fake-ssh.sh stands in for ssh(1) and models documented behavior; it does not prove ssh itself.

setup() {
  load ../lib/lab
  LAB=$BATS_TEST_DIRNAME
  FAKE_STATE=$BATS_TEST_TMPDIR/state
  mkdir -p "$FAKE_STATE"
  HOSTS=$BATS_TEST_TMPDIR/hosts
  export FAKE_STATE
  export FANOUT_SSH=$LAB/fake-ssh.sh
}

# hosts NAME...: write the host file, one name per line.
hosts() {
  printf '%s\n' "$@" >"$HOSTS"
}

# xargs_flavor: gnu, busybox, or bsd (anything else), from what xargs says about itself.
xargs_flavor() {
  local out
  out=$(xargs --version 2>&1 </dev/null) || true
  case $out in
    *"GNU findutils"*) echo gnu ;;
    *BusyBox*) echo busybox ;;
    *) echo bsd ;;
  esac
}

# peak LOG: the largest number in LOG (the overlap counts fake-ssh.sh recorded).
count_lines() {
  local n
  n=$(wc -l <"$1")
  echo "${n//[[:space:]]/}"
}

peak() {
  local all
  all=$(sort -n "$1")
  echo "${all##*$'\n'}"
}

@test "each host gets a verdict, and the fleet keeps going after an ssh exit of 255" {
  hosts ok1 fail1 down1 ok2
  # shellcheck disable=SC2016 # the expansion belongs to the remote shell
  run_lab "$LAB/fanout.sh" -j 1 -d "$BATS_TEST_TMPDIR/out" -f "$HOSTS" -- \
    'case "$FAKE_HOST" in fail*) exit 3 ;; esac; echo "up $FAKE_HOST"'
  want='ok1 [ok]
ok1: up ok1
fail1 [failed rc=3]
down1 [unreachable rc=255]
down1 (stderr): ssh: connect to host down1 port 22: Connection refused
ok2 [ok]
ok2: up ok2
summary ok=2 failed=1 unreachable=1 timeout=0 no-result=0 total=4'
  [ "$status" -eq 6 ]
  [ "$output" = "$want" ]
  # ok2 comes after down1 and still ran: the 255 did not abort the pool.
  n=$(count_lines "$FAKE_STATE/calls.log")
  [ "$n" = 4 ]
}

@test "a bare xargs stops launching at the first child that exits 255" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'printf "%s\n" down1 ok1 ok2 | xargs -n 1 -I{} "$1" -n -- {} true' _ "$LAB/fake-ssh.sh"
  # POSIX.1-2024 XCU xargs: exit status 255 means write a diagnostic and stop. The status
  # itself is 124 in GNU findutils and BusyBox (documented) and 1 in the BSD xargs on macOS.
  case $(xargs_flavor) in
    gnu | busybox) [ "$status" -eq 124 ] ;;
    bsd) [ "$status" -eq 1 ] ;;
    *) false ;;
  esac
  got=$(<"$FAKE_STATE/calls.log")
  [ "$got" = "down1|true" ]
}

@test "an exit of 255 from the remote command looks exactly like an ssh failure" {
  hosts ok1 denied1
  run_lab "$LAB/fanout.sh" -j 1 -d "$BATS_TEST_TMPDIR/out" -f "$HOSTS" -- 'exit 255'
  [ "$status" -eq 4 ]
  case $output in
    "ok1 [unreachable rc=255]"*) ;;
    *) false ;;
  esac
  case $output in
    *"denied1 [unreachable rc=255]"*"Permission denied (publickey)."*) ;;
    *) false ;;
  esac
}

@test "-j caps how many ssh processes run at once" {
  hosts slow1 slow2 slow3 slow4 slow5 slow6
  run_lab "$LAB/fanout.sh" -j 3 -d "$BATS_TEST_TMPDIR/out" -f "$HOSTS" -- true
  [ "$status" -eq 0 ]
  case $output in
    *"summary ok=6 failed=0 unreachable=0 timeout=0 no-result=0 total=6") ;;
    *) false ;;
  esac
  n=$(count_lines "$FAKE_STATE/overlap.log")
  [ "$n" = 6 ]
  top=$(peak "$FAKE_STATE/overlap.log")
  [ "$top" = 3 ]
}

@test "-j 1 runs the hosts one after another" {
  hosts slow1 slow2 slow3
  run_lab "$LAB/fanout.sh" -j 1 -d "$BATS_TEST_TMPDIR/out" -f "$HOSTS" -- true
  [ "$status" -eq 0 ]
  n=$(count_lines "$FAKE_STATE/overlap.log")
  [ "$n" = 3 ]
  top=$(peak "$FAKE_STATE/overlap.log")
  [ "$top" = 1 ]
}

@test "output follows the host file, not the order hosts finish" {
  hosts slow1 ok1
  # shellcheck disable=SC2016 # the expansion belongs to the remote shell
  run_lab "$LAB/fanout.sh" -j 2 -d "$BATS_TEST_TMPDIR/out" -f "$HOSTS" -- 'echo "$FAKE_HOST"'
  want='slow1 [ok]
slow1: slow1
ok1 [ok]
ok1: ok1
summary ok=2 failed=0 unreachable=0 timeout=0 no-result=0 total=2'
  [ "$status" -eq 0 ]
  [ "$output" = "$want" ]
}

@test "-t kills a command that runs too long and leaves no process behind" {
  hosts hang1 ok1
  run_lab "$LAB/fanout.sh" -j 2 -t 1 -d "$BATS_TEST_TMPDIR/out" -f "$HOSTS" -- true
  want='hang1 [timeout]
ok1 [ok]
summary ok=1 failed=0 unreachable=0 timeout=1 no-result=0 total=2'
  [ "$status" -eq 8 ]
  [ "$output" = "$want" ]
  pid=$(cat "$FAKE_STATE/hang.pid")
  if kill -0 "$pid" 2>/dev/null; then
    false
  fi
}

@test "a loop that runs ssh without -n lets the first host swallow the host list" {
  hosts ok1 ok2 ok3
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'while read -r h; do "$1" -T -- "$h" true; done <"$2"' _ "$LAB/fake-ssh.sh" "$HOSTS"
  [ "$status" -eq 0 ]
  got=$(<"$FAKE_STATE/calls.log")
  [ "$got" = "ok1|true" ]
}

@test "fanout visits every host because the worker passes -n and -- before the host" {
  hosts ok1 ok2 ok3
  run_lab "$LAB/fanout.sh" -j 1 -d "$BATS_TEST_TMPDIR/out" -f "$HOSTS" -- true
  [ "$status" -eq 0 ]
  n=$(count_lines "$FAKE_STATE/calls.log")
  [ "$n" = 3 ]
  first=$(head -n 1 "$FAKE_STATE/argv.log")
  [ "$first" = "-n -T -o BatchMode=yes -o ConnectTimeout=10 -- ok1 true" ]
}

@test "single quotes defer expansion to the remote shell, double quotes expand it here" {
  hosts a1 b1
  # shellcheck disable=SC2016 # the expansion belongs to the remote shell
  run_lab "$LAB/fanout.sh" -j 1 -d "$BATS_TEST_TMPDIR/remote" -f "$HOSTS" -- 'echo "$FAKE_HOST"'
  [ "$status" -eq 0 ]
  case $output in
    *"a1: a1"*"b1: b1"*) ;;
    *) false ;;
  esac
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'FAKE_HOST=LOCAL; "$1" -j 1 -d "$2" -f "$3" -- echo "$FAKE_HOST"' _ \
    "$LAB/fanout.sh" "$BATS_TEST_TMPDIR/local" "$HOSTS"
  [ "$status" -eq 0 ]
  case $output in
    *"a1: LOCAL"*"b1: LOCAL"*) ;;
    *) false ;;
  esac
}

@test "the command words are joined with spaces and parsed a second time by the remote shell" {
  hosts a1
  run_lab "$LAB/fanout.sh" -j 1 -d "$BATS_TEST_TMPDIR/one" -f "$HOSTS" -- echo 'a   b'
  [ "$status" -eq 0 ]
  first=$(head -n 1 "$FAKE_STATE/calls.log")
  [ "$first" = "a1|echo a   b" ]
  case $output in
    *"a1: a b"*) ;;
    *) false ;;
  esac
  run_lab "$LAB/fanout.sh" -j 1 -d "$BATS_TEST_TMPDIR/two" -f "$HOSTS" -- echo "'a   b'"
  [ "$status" -eq 0 ]
  case $output in
    *"a1: a   b"*) ;;
    *) false ;;
  esac
}

@test "a host name that could be read as an ssh option or as shell syntax is refused before anything runs" {
  # shellcheck disable=SC2016 # literal shell syntax is the point
  for bad in '-oProxyCommand=touch-pwned' 'a;b' 'bad host' '$(id)' 'a`b'; do
    printf '%s\n' ok1 "$bad" >"$HOSTS"
    rm -rf "$BATS_TEST_TMPDIR/out"
    run_lab "$LAB/fanout.sh" -d "$BATS_TEST_TMPDIR/out" -f "$HOSTS" -- true
    [ "$status" -eq 64 ]
    [ "$output" = "fanout: unsafe host name: $bad" ]
    [ ! -e "$BATS_TEST_TMPDIR/out" ]
    [ ! -e "$FAKE_STATE/calls.log" ]
  done
  hosts deploy@web-1.example.com
  run_lab "$LAB/fanout.sh" -d "$BATS_TEST_TMPDIR/out" -f "$HOSTS" -- true
  [ "$status" -eq 0 ]
}

@test "-n prints a copy-pasteable ssh line per host and runs nothing" {
  hosts ok1 ok2
  export FANOUT_SSH=ssh
  run_lab "$LAB/fanout.sh" -n -d "$BATS_TEST_TMPDIR/out" -f "$HOSTS" -- echo "it's"
  want="ok1: ssh -n -T -o BatchMode=yes -o ConnectTimeout=10 -- ok1 'echo it'\\''s'
ok2: ssh -n -T -o BatchMode=yes -o ConnectTimeout=10 -- ok2 'echo it'\\''s'"
  [ "$status" -eq 0 ]
  [ "$output" = "$want" ]
  [ ! -e "$BATS_TEST_TMPDIR/out" ]
  [ ! -e "$FAKE_STATE/calls.log" ]
  # The quoted word must parse back to the original command string.
  quoted=${output#*-- ok1 }
  quoted=${quoted%%$'\n'*}
  # shellcheck disable=SC2016 # the code belongs to the shell under test
  run_lab_c 'eval "set -- $1"; printf "%s\n" "$1"' _ "$quoted"
  [ "$output" = "echo it's" ]
}

@test "comments, blanks, surrounding blanks and duplicates in the host file are handled" {
  printf '%s\n' '# the fleet' 'ok1' '' 'ok1   # again' "$(printf '\t ok2 ')" >"$HOSTS"
  run_lab "$LAB/fanout.sh" -j 1 -d "$BATS_TEST_TMPDIR/out" -f "$HOSTS" -- true
  [ "$status" -eq 0 ]
  got=$(<"$FAKE_STATE/calls.log")
  [ "$got" = "ok1|true
ok2|true" ]
}

@test "usage errors exit 64 and create nothing" {
  hosts ok1
  mkdir "$BATS_TEST_TMPDIR/exists"
  run_lab "$LAB/fanout.sh" -j 0 -d "$BATS_TEST_TMPDIR/out" -f "$HOSTS" -- true
  [ "$status" -eq 64 ]
  run_lab "$LAB/fanout.sh" -j many -d "$BATS_TEST_TMPDIR/out" -f "$HOSTS" -- true
  [ "$status" -eq 64 ]
  run_lab "$LAB/fanout.sh" -t -1 -d "$BATS_TEST_TMPDIR/out" -f "$HOSTS" -- true
  [ "$status" -eq 64 ]
  run_lab "$LAB/fanout.sh" -f "$HOSTS" -- true
  [ "$status" -eq 64 ]
  run_lab "$LAB/fanout.sh" -d "$BATS_TEST_TMPDIR/out" -- true
  [ "$status" -eq 64 ]
  run_lab "$LAB/fanout.sh" -d "$BATS_TEST_TMPDIR/out" -f "$HOSTS"
  [ "$status" -eq 64 ]
  run_lab "$LAB/fanout.sh" -d "$BATS_TEST_TMPDIR/exists" -f "$HOSTS" -- true
  [ "$status" -eq 64 ]
  [ "$output" = "fanout: cannot create $BATS_TEST_TMPDIR/exists" ]
  : >"$HOSTS"
  run_lab "$LAB/fanout.sh" -d "$BATS_TEST_TMPDIR/out" -f "$HOSTS" -- true
  [ "$status" -eq 64 ]
  [ "$output" = "fanout: no hosts in $HOSTS" ]
  [ ! -e "$BATS_TEST_TMPDIR/out" ]
  [ ! -e "$FAKE_STATE/calls.log" ]
}

@test "a host whose worker recorded nothing is reported, never counted as success" {
  hosts ok1 ok2
  export FANOUT_WORKER=true
  run_lab "$LAB/fanout.sh" -d "$BATS_TEST_TMPDIR/out" -f "$HOSTS" -- true
  want='ok1 [no-result]
ok2 [no-result]
summary ok=0 failed=0 unreachable=0 timeout=0 no-result=2 total=2'
  [ "$status" -eq 1 ]
  [ "$output" = "$want" ]
}

@test "a killed job reports a shell-specific status, so the worker records timeouts from a flag" {
  # shellcheck disable=SC2016 # the code belongs to the shell under test
  run_lab_c '
    /bin/sleep 30 &
    p=$!
    n=0
    while :; do
      if [ -r "/proc/$p/comm" ]; then c=$(/bin/cat "/proc/$p/comm"); else c=$(ps -o comm= -p "$p"); fi
      case $c in
        *sleep) break ;;
        *) ;;
      esac
      n=$((n + 1))
      [ "$n" -lt 100 ] || exit 99
      /bin/sleep 0.1
    done
    kill "$p"
    { wait "$p"; } 2>/dev/null
    echo "$?"
  '
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | posh | mksh) [ "$output" = 143 ] ;;
    ksh93) [ "$output" = 271 ] ;;
    yash) [ "$output" = 399 ] ;;
    *) false ;;
  esac
}
