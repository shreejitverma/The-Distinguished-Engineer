#!/usr/bin/env bats
# Signal propagation to children: what a shell does, and does not do, with a signal aimed at it.
# tree.sh builds a process tree under one signal setup, hold.c records what each process inherited,
# newsession.c makes the tree the leader of its own session so a test can signal "the group" safely.

setup() {
  load ../lib/lab
  dir=$BATS_TEST_TMPDIR
  lab=$BATS_TEST_DIRNAME
  TREE=$lab/tree.sh
  HOLD=$dir/hold
  NEWSESSION=$dir/newsession
  ORPHAN=$dir/orphanwatch
  "${CC:-cc}" -O1 -Wall -Wextra -Werror -o "$HOLD" "$lab/hold.c"
  "${CC:-cc}" -O1 -Wall -Wextra -Werror -o "$NEWSESSION" "$lab/newsession.c"
  "${CC:-cc}" -O1 -Wall -Wextra -Werror -o "$ORPHAN" "$lab/orphanwatch.c"
  pgid=
}

teardown() {
  local f line pid
  # Kill the whole tree (the group), then every probe a test recorded, so nothing outlives the test.
  if [ -n "$pgid" ]; then
    kill -KILL -- "-$pgid" 2>/dev/null || true
    wait "$pgid" 2>/dev/null || true
  fi
  for f in "$dir"/*.info; do
    [ -e "$f" ] || continue
    read -r line <"$f" || continue
    pid=${line%% *}
    pid=${pid#pid=}
    kill -KILL "$pid" 2>/dev/null || true
  done
}

# launch MODE [NEWSESSION_OPTION]: start `tree.sh MODE` under the shell under test, as the leader of a
# new session (so its pid is also the process group id), with default signal dispositions.
# This is the one place that starts the shell directly rather than through run_lab: the test must
# keep running to signal the tree while it runs, and `run` would block until it exits.
launch() {
  lab_shell_words
  "$NEWSESSION" ${2:+"$2"} "${LAB_SHELL_WORDS[@]}" "$TREE" "$1" "$dir" "$HOLD" >"$dir/tree.out" 2>&1 3>&- &
  pgid=$!
}

# ready NAME: wait until the hold probe NAME exists, or until the file NAME (when it has a dot) is non-empty.
ready() {
  case $1 in
    *.*) lab_poll 10 test -s "$dir/$1" ;;
    *) lab_poll 10 test -e "$dir/$1.info" ;;
  esac
}

# info NAME KEY: print one field of NAME.info (pid, ppid, pgid, sid, INT, QUIT, TERM, HUP).
info() {
  local line field
  read -r line <"$dir/$1.info" || return 1
  # shellcheck disable=SC2086,SC2248 # the info line is split on spaces on purpose
  for field in $line; do
    case $field in
      "$2="*)
        printf '%s\n' "${field#*=}"
        return 0
        ;;
      *) ;;
    esac
  done
  return 1
}

# is_info NAME KEY VALUE: true when field KEY of probe NAME equals VALUE.
is_info() {
  local got
  got=$(info "$1" "$2") || return 1
  [ "$got" = "$3" ]
}

# pstate PID: print the process state letter, or nothing when the process does not exist.
pstate() {
  local k v
  if [ -r "/proc/$1/status" ]; then
    while read -r k v; do
      if [ "$k" = "State:" ]; then
        printf '%s\n' "${v%% *}"
        return 0
      fi
    done <"/proc/$1/status"
    return 0
  fi
  ps -o stat= -p "$1" 2>/dev/null || true
}

# gone PID: true when the process no longer runs (a zombie nobody has waited for counts as gone).
gone() {
  local state
  state=$(pstate "$1")
  case $state in
    "" | Z*) return 0 ;;
    *) return 1 ;;
  esac
}

# alive PID: true when the process exists and is not a zombie.
alive() {
  local state
  state=$(pstate "$1")
  case $state in
    "" | Z*) return 1 ;;
    *) return 0 ;;
  esac
}

@test "naive: a TERM that kills the shell leaves its background child running, except in mksh" {
  launch naive
  ready c
  shellpid=$(cat "$dir/shell.pid")
  is_info c ppid "$shellpid"
  childpid=$(info c pid)
  kill -TERM "$shellpid"
  lab_poll 10 gone "$shellpid"
  case $(lab_shell_family) in
    # mksh catches TERM and, as it dies, sends it on to its process group, which here holds the child.
    mksh) lab_poll 10 gone "$childpid" ;;
    *) alive "$childpid" ;;
  esac
}

@test "forward: a TERM trap that forwards the signal takes the child down with the shell" {
  launch forward
  ready c
  ready child.pid
  shellpid=$(cat "$dir/shell.pid")
  childpid=$(info c pid)
  recorded=$(cat "$dir/child.pid")
  [ "$recorded" = "$childpid" ]
  kill -TERM "$shellpid"
  lab_poll 10 gone "$childpid"
  lab_poll 10 gone "$shellpid"
}

@test "exec: the shell becomes the program, so there is no wrapper to leave a child behind" {
  launch exec
  ready c
  shellpid=$(cat "$dir/shell.pid")
  [ "$shellpid" = "$pgid" ]
  is_info c pid "$shellpid"
  kill -TERM "$shellpid"
  lab_poll 10 gone "$shellpid"
}

@test "fgtrap: a trap on TERM waits for the foreground command (POSIX XCU 2.12)" {
  launch fgtrap
  ready c
  shellpid=$(cat "$dir/shell.pid")
  childpid=$(info c pid)
  kill -TERM "$shellpid"
  sleep 1
  # One second later the foreground command still runs and the trap has not run.
  alive "$childpid"
  [ ! -e "$dir/trap.state" ]
  # The trap runs only after the command finished, so it sees the child dead.
  lab_poll 10 test -s "$dir/trap.state"
  state=$(cat "$dir/trap.state")
  [ "$state" = dead ]
  lab_poll 10 test -s "$dir/after"
}

@test "waittrap: a trapped TERM interrupts wait at once and wait reports a status above 128" {
  launch waittrap
  ready c
  shellpid=$(cat "$dir/shell.pid")
  kill -TERM "$shellpid"
  lab_poll 10 test -s "$dir/trap.state"
  lab_poll 10 test -s "$dir/wait.status"
  # The trap ran while the background child was still running: wait did not wait for it.
  state=$(cat "$dir/trap.state")
  [ "$state" = alive ]
  wstatus=$(cat "$dir/wait.status")
  case $(lab_shell_family) in
    ksh93) [ "$wstatus" -eq 1 ] ;;
    yash) [ "$wstatus" -eq 399 ] ;;
    bash | zsh | zsh-sh | dash | busybox | mksh | posh) [ "$wstatus" -eq 143 ] ;;
    *) false ;;
  esac
}

@test "pipeline: the bang parameter of an asynchronous pipeline names the last stage, and a kill misses the first" {
  launch pipeline
  ready s1
  ready s2
  ready bang.pid
  bang=$(cat "$dir/bang.pid")
  first=$(info s1 pid)
  last=$(info s2 pid)
  [ "$first" != "$last" ]
  [ "$bang" = "$last" ]
  kill -TERM "$bang"
  lab_poll 10 gone "$last"
  alive "$first"
}

@test "group: one signal to the process group reaches every descendant, even under a subshell" {
  launch group
  ready a
  ready b
  ready c
  # The shell is the group leader and every command it started shares its group (no job control).
  shellpid=$(cat "$dir/shell.pid")
  [ "$shellpid" = "$pgid" ]
  is_info a pgid "$pgid"
  is_info b pgid "$pgid"
  is_info c pgid "$pgid"
  is_info a sid "$pgid"
  apid=$(info a pid)
  bpid=$(info b pid)
  cpid=$(info c pid)
  kill -TERM -- "-$pgid"
  lab_poll 10 gone "$apid"
  lab_poll 10 gone "$bpid"
  lab_poll 10 gone "$cpid"
  lab_poll 10 gone "$pgid"
}

@test "async: a background command inherits INT and QUIT as ignored when job control is off" {
  launch async
  ready c
  int=$(info c INT)
  quit=$(info c QUIT)
  is_info c TERM dfl
  is_info c HUP dfl
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | ksh93 | yash)
      [ "$int" = ign ]
      [ "$quit" = ign ]
      ;;
    posh)
      # posh 0.14.1 leaves both at the default in an asynchronous list.
      [ "$int" = dfl ]
      [ "$quit" = dfl ]
      ;;
    mksh)
      case $(lab_shell_version) in
        *2020*)
          [ "$int" = dfl ]
          [ "$quit" = dfl ]
          ;;
        *)
          [ "$int" = ign ]
          [ "$quit" = ign ]
          ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "fg: a foreground command inherits default dispositions" {
  launch fg
  ready c
  is_info c INT dfl
  is_info c QUIT dfl
  is_info c TERM dfl
  is_info c HUP dfl
  # Not in the background: the command shares the shell's group.
  is_info c pgid "$pgid"
}

@test "ign: a signal the shell ignores stays ignored in the commands it runs" {
  launch ign
  ready c
  is_info c TERM ign
  is_info c INT dfl
}

@test "handler: a signal the shell traps is reset to the default across exec" {
  launch handler
  ready c
  is_info c TERM dfl
}

@test "entry-ignored: a signal ignored on entry cannot be trapped in a non-interactive shell, except in zsh" {
  launch handler -i
  ready c
  case $(lab_shell_family) in
    bash | dash | busybox | mksh | ksh93 | yash | posh)
      is_info c TERM ign
      ;;
    zsh | zsh-sh)
      # zsh lets the script trap a signal that was ignored on entry, which POSIX forbids
      # (XCU trap): the trap resets the disposition for the child.
      is_info c TERM dfl
      ;;
    *) false ;;
  esac
}

@test "leave: a shell that exits without waiting leaves its background child running, reparented" {
  launch leave
  ready c
  ready child.pid
  shellpid=$(cat "$dir/shell.pid")
  childpid=$(info c pid)
  is_info c ppid "$shellpid"
  recorded=$(cat "$dir/child.pid")
  [ "$recorded" = "$childpid" ]
  lab_poll 10 gone "$shellpid"
  alive "$childpid"
}

@test "status: a child killed by TERM is reported as 128+15 (256+15 in ksh93, 384+15 in yash)" {
  run_lab "$TREE" status "$dir" "$HOLD"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | mksh | posh) [ "$output" = "status=143" ] ;;
    ksh93) [ "$output" = "status=271" ] ;;
    yash) [ "$output" = "status=399" ] ;;
    *) false ;;
  esac
}

@test "exec optimization: the last command of sh -c replaces the shell in some shells and forks in others" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'echo "$$"; echo prefix >/dev/null; "$1" "$2" 1' sh "$HOLD" "$dir/c"
  [ "$status" -eq 0 ]
  shellpid=$output
  childpid=$(info c pid)
  childppid=$(info c ppid)
  case $(lab_shell_family) in
    bash)
      case $(lab_shell_version) in
        3.* | 4.* | 5.0.*)
          [ "$childpid" != "$shellpid" ]
          [ "$childppid" = "$shellpid" ]
          ;;
        *) [ "$childpid" = "$shellpid" ] ;;
      esac
      ;;
    zsh | zsh-sh | ksh93 | yash | busybox) [ "$childpid" = "$shellpid" ] ;;
    mksh | posh)
      [ "$childpid" != "$shellpid" ]
      [ "$childppid" = "$shellpid" ]
      ;;
    dash)
      # dash reports no version and the two releases differ (eval.c): 0.5.12 forks the last command
      # (measured in the shell matrix) and 0.5.13 and later exec it in place. Either way the probe
      # is exactly the shell's own process or its direct child, never anything else.
      if [ "$childpid" = "$shellpid" ]; then
        :
      else
        [ "$childppid" = "$shellpid" ]
      fi
      ;;
    *) false ;;
  esac
}

@test "orphan: a child whose parent exits gets no signal and is reparented" {
  mkdir "$dir/o"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '"$1" "$2"' sh "$ORPHAN" "$dir/o"
  [ "$status" -eq 0 ]
  lab_poll 10 test -s "$dir/o/watcher.result"
  result=$(cat "$dir/o/watcher.result")
  kernel=$(uname -s)
  case $kernel in
    Linux) [ "$result" = "result=orphaned supported=yes" ] ;;
    *) [ "$result" = "result=orphaned supported=no" ] ;;
  esac
}

@test "pdeathsig: PR_SET_PDEATHSIG delivers TERM to the child when the parent dies (Linux only)" {
  mkdir "$dir/p"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '"$1" -p "$2"' sh "$ORPHAN" "$dir/p"
  [ "$status" -eq 0 ]
  lab_poll 10 test -s "$dir/p/watcher.result"
  result=$(cat "$dir/p/watcher.result")
  kernel=$(uname -s)
  case $kernel in
    Linux) [ "$result" = "result=pdeathsig supported=yes" ] ;;
    *) [ "$result" = "result=orphaned supported=no" ] ;;
  esac
}

@test "an unknown mode is rejected with status 2" {
  run_lab "$TREE" bogus "$dir" "$HOLD"
  [ "$status" -eq 2 ]
  case $output in
    *"unknown mode bogus"*) ;;
    *) false ;;
  esac
}

@test "newsession without a command prints usage and exits 2" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '"$1"' sh "$NEWSESSION"
  [ "$status" -eq 2 ]
  case $output in
    *usage*) ;;
    *) false ;;
  esac
}

@test "forktrap: in zsh a trap that runs an external command lets wait resume until the child exits" {
  launch forktrap
  ready c
  shellpid=$(cat "$dir/shell.pid")
  kill -TERM "$shellpid"
  lab_poll 10 test -s "$dir/trap.state"
  state=$(cat "$dir/trap.state")
  [ "$state" = alive ]
  lab_poll 10 test -s "$dir/wait.status"
  wstatus=$(cat "$dir/wait.status")
  case $(lab_shell_family) in
    # The trap's own child exits with SIGCHLD, zsh's wait loop then sees that as its last signal
    # and goes back to waiting, so wait reports hold's own exit 0 after its 3 second alarm.
    zsh | zsh-sh) [ "$wstatus" -eq 0 ] ;;
    ksh93) [ "$wstatus" -eq 1 ] ;;
    yash) [ "$wstatus" -eq 399 ] ;;
    bash | dash | busybox | mksh | posh) [ "$wstatus" -eq 143 ] ;;
    *) false ;;
  esac
}
