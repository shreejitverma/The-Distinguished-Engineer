#!/usr/bin/env bats
# Tests for the agent-friendly output and errors lab.
# Scripts under test: agent-wrap.sh, taskq.sh, progress.sh, emit.sh.
# C probes (compiled once per file with ${CC:-cc}): ttyrun.c runs a command on a pseudo-terminal,
# bufprobe.c shows stdio buffering on a pipe.

setup_file() {
  export TTYRUN=$BATS_FILE_TMPDIR/ttyrun
  export BUFPROBE=$BATS_FILE_TMPDIR/bufprobe
  "${CC:-cc}" -Wall -Wextra -Werror -O1 -o "$TTYRUN" "$BATS_TEST_DIRNAME/ttyrun.c"
  "${CC:-cc}" -Wall -Wextra -Werror -O1 -o "$BUFPROBE" "$BATS_TEST_DIRNAME/bufprobe.c"
}

setup() {
  load ../lib/lab
  DIR=$BATS_TEST_DIRNAME
  TASKS=$BATS_TEST_TMPDIR/tasks.tsv
  printf '%s\t%s\t%s\n' \
    1 open 'Fix auth bug' \
    2 closed 'Add pagination' \
    3 open 'Title with "quotes" and back\slash' \
    4 open 'Plain' \
    5 closed 'Done item' >"$TASKS"
  export TASKQ_FILE=$TASKS
  export TMPDIR=$BATS_TEST_TMPDIR
  export TERM=xterm
  unset NO_COLOR
  ESC=$(printf '\033')
}

# contains HAYSTACK NEEDLE: succeed when NEEDLE occurs in HAYSTACK (a plain command, so a miss fails the test).
contains() {
  case $1 in
    *"$2"*) return 0 ;;
    *) return 1 ;;
  esac
}

# refute_contains HAYSTACK NEEDLE: fail the test when NEEDLE occurs in HAYSTACK.
refute_contains() {
  if contains "$1" "$2"; then
    return 1
  fi
}

# bytes_of FILE: set `bytes` to the size of FILE in bytes, as a plain number.
bytes_of() {
  bytes=$(wc -c <"$1")
  bytes=$((bytes + 0))
}

# run_split SCRIPT [ARG...]: run SCRIPT sourced by the shell under test with its stderr in a file.
# stdout lands in $output, stderr in $ERR_TEXT and in the file $ERRF.
run_split() {
  ERRF=$BATS_TEST_TMPDIR/stderr
  export ERRF
  # shellcheck disable=SC2016 # these expansions belong to the shell under test
  run_lab_c 'f=$1; shift; . "$f" 2>"$ERRF"' sh "$@"
  ERR_TEXT=$(cat "$ERRF")
}

# run_pty COMMAND [ARG...]: run COMMAND on a pseudo-terminal, started by the shell under test.
run_pty() {
  # shellcheck disable=SC2016 # these expansions belong to the shell under test
  run_lab_c '"$@"' sh "$TTYRUN" "$@"
}

# pty_script SCRIPT [ARG...]: run SCRIPT under the shell under test, on a pseudo-terminal.
pty_script() {
  lab_shell_words
  run_pty "${LAB_SHELL_WORDS[@]}" "$@"
}

# ---------------------------------------------------------------------------
# Buffering: what a harness that merges stderr into stdout sees

@test "stdout on a pipe is block buffered: merged stderr lines overtake earlier stdout lines" {
  # shellcheck disable=SC2016 # these expansions belong to the shell under test
  run_lab_c '"$1" order default 2>&1' sh "$BUFPROBE"
  [ "$status" -eq 0 ]
  case $("$BUFPROBE" libc) in
    glibc | apple) expected=$(printf 'ERR 1\nERR 2\nERR 3\nOUT 1\nOUT 2\nOUT 3') ;;
    # musl starts stdout line buffered and switches to full buffering in the first write, which carries OUT 1
    musl) expected=$(printf 'OUT 1\nERR 1\nERR 2\nERR 3\nOUT 2\nOUT 3') ;;
    *) false ;;
  esac
  [ "$output" = "$expected" ]
}

@test "line buffering and no buffering keep stdout and stderr in program order" {
  expected=$(printf 'OUT 1\nERR 1\nOUT 2\nERR 2\nOUT 3\nERR 3')
  for mode in line none; do
    # shellcheck disable=SC2016 # these expansions belong to the shell under test
    run_lab_c '"$1" order "$2" 2>&1' sh "$BUFPROBE" "$mode"
    [ "$status" -eq 0 ]
    [ "$output" = "$expected" ]
  done
}

@test "the stdout buffer on a pipe holds at least 512 bytes before the first flush" {
  # shellcheck disable=SC2016 # these expansions belong to the shell under test
  run_lab_c '"$1" fill 2>&1' sh "$BUFPROBE"
  [ "$status" -eq 0 ]
  before=${output%%x*}
  echo "stdio buffer on a pipe: ${#before} bytes" >&3
  [ "${#before}" -ge 512 ]
  xs=${output//./}
  dots=${output//x/}
  [ "${#xs}" -eq 20000 ]
  [ "${#dots}" -eq 20000 ]
}

@test "a process killed by SIGKILL loses block-buffered stdout but keeps line-buffered stdout" {
  # shellcheck disable=SC2016 # these expansions belong to the shell under test
  run_lab_c '"$1" crash default 2>&1' sh "$BUFPROBE"
  refute_contains "$output" "before crash"
  case $("$BUFPROBE" libc) in
    glibc | apple) refute_contains "$output" "started" ;;
    # musl's first write, before it switches to full buffering, carries the first line
    musl) contains "$output" "started" ;;
    *) false ;;
  esac
  # shellcheck disable=SC2016 # these expansions belong to the shell under test
  run_lab_c '"$1" crash line 2>&1' sh "$BUFPROBE"
  contains "$output" "started"
  contains "$output" "before crash"
}

# ---------------------------------------------------------------------------
# Terminal detection: the same command prints different bytes on a terminal and on a pipe

@test "a pipe has no terminal on stdout; a pseudo-terminal has one on all three descriptors" {
  run_lab_c '[ -t 1 ]'
  [ "$status" -eq 1 ]
  run_pty /bin/sh -c '[ -t 0 ] && [ -t 1 ] && [ -t 2 ]'
  [ "$status" -eq 0 ]
  run_pty /bin/sh -c '[ -t 1 ]'
  [ "$status" -eq 0 ]
}

@test "terminal output has a carriage return before every newline, pipe output does not" {
  # shellcheck disable=SC2016 # these expansions belong to the shell under test
  run_lab_c '"$@" | od -An -tx1 | tr -d " "' sh "$TTYRUN" /bin/sh -c 'printf "a\n"'
  [ "$output" = "610d0a" ]
  # shellcheck disable=SC2016 # these expansions belong to the shell under test
  run_lab_c '"$@" | od -An -tx1 | tr -d " "' sh /bin/sh -c 'printf "a\n"'
  [ "$output" = "610a" ]
}

@test "ls writes one name per line on a pipe (POSIX) and a single row of columns on a terminal" {
  mkdir "$BATS_TEST_TMPDIR/ls"
  touch "$BATS_TEST_TMPDIR/ls/a" "$BATS_TEST_TMPDIR/ls/b" "$BATS_TEST_TMPDIR/ls/c"
  # shellcheck disable=SC2016 # these expansions belong to the shell under test
  run_lab_c 'ls "$1"' sh "$BATS_TEST_TMPDIR/ls"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  run_pty ls "$BATS_TEST_TMPDIR/ls"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
}

@test "taskq colors only on a terminal, when NO_COLOR is unset or empty and TERM is not dumb" {
  run_lab "$DIR/taskq.sh" list
  [ "$status" -eq 0 ]
  refute_contains "$output" "$ESC"
  pty_script "$DIR/taskq.sh" list
  [ "$status" -eq 0 ]
  contains "$output" "${ESC}[1mopen${ESC}[0m"
  NO_COLOR='' pty_script "$DIR/taskq.sh" list
  contains "$output" "${ESC}[1mopen${ESC}[0m"
  NO_COLOR=1 pty_script "$DIR/taskq.sh" list
  [ "$status" -eq 0 ]
  refute_contains "$output" "$ESC"
  TERM=dumb pty_script "$DIR/taskq.sh" list
  [ "$status" -eq 0 ]
  refute_contains "$output" "$ESC"
}

@test "a progress meter that rewrites one line costs 5001 bytes for 1000 updates, one line per 10 percent costs 141" {
  run_split "$DIR/progress.sh" --force-cr 1000
  [ "$status" -eq 0 ]
  [ "$output" = "done" ]
  bytes_of "$ERRF"
  cr_bytes=$bytes
  run_split "$DIR/progress.sh" --force-lines 1000
  bytes_of "$ERRF"
  line_bytes=$bytes
  echo "1000 updates: carriage-return meter $cr_bytes bytes, line meter $line_bytes bytes" >&3
  [ "$cr_bytes" -eq 5001 ]
  [ "$line_bytes" -eq 141 ]
}

@test "progress in auto mode prints lines on a pipe and carriage-return updates on a terminal" {
  run_split "$DIR/progress.sh" 1000
  [ "$status" -eq 0 ]
  bytes_of "$ERRF"
  [ "$bytes" -eq 141 ]
  cr=$(printf '\r')
  refute_contains "$ERR_TEXT" "$cr"
  contains "$ERR_TEXT" "progress: 100%"
  pty_script "$DIR/progress.sh" 20
  [ "$status" -eq 0 ]
  contains "$output" "${cr}  5%${cr} 10%"
  refute_contains "$output" "progress:"
}

# ---------------------------------------------------------------------------
# Exit status: the verdict channel

@test "a missing command is 127 and a file that is not executable is 126" {
  : >"$BATS_TEST_TMPDIR/plain"
  run_lab_c 'no-such-command-xyz 2>/dev/null; echo "$?"'
  [ "$output" = "127" ]
  # shellcheck disable=SC2016 # these expansions belong to the shell under test
  run_lab_c '"$1" 2>/dev/null; echo "$?"' sh "$BATS_TEST_TMPDIR/plain"
  [ "$output" = "126" ]
}

@test "grep exits 1 for no match, which is not an error, and above 1 for an error" {
  printf 'alpha\n' >"$BATS_TEST_TMPDIR/f"
  # shellcheck disable=SC2016 # these expansions belong to the shell under test
  run_lab_c 'grep alpha "$1"' sh "$BATS_TEST_TMPDIR/f"
  [ "$status" -eq 0 ]
  [ "$output" = "alpha" ]
  # shellcheck disable=SC2016 # these expansions belong to the shell under test
  run_lab_c 'grep needle "$1"' sh "$BATS_TEST_TMPDIR/f"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  # shellcheck disable=SC2016 # these expansions belong to the shell under test
  run_lab_c 'LC_ALL=C grep needle "$1" 2>&1' sh "$BATS_TEST_TMPDIR/missing"
  [ "$status" -gt 1 ]
  contains "$output" "No such file or directory"
}

@test "diagnostic text and exit status for the same failure differ between ls implementations" {
  ver=$(ls --version 2>&1 || true)
  # shellcheck disable=SC2016 # these expansions belong to the shell under test
  run_lab_c 'LC_ALL=C ls /nonexistent-lab-path 2>&1'
  case $ver in
    *GNU* | *uutils*)
      [ "$status" -eq 2 ]
      [ "$output" = "ls: cannot access '/nonexistent-lab-path': No such file or directory" ]
      ;;
    *)
      [ "$status" -ge 1 ]
      [ "$output" = "ls: /nonexistent-lab-path: No such file or directory" ]
      ;;
  esac
}

@test "a pipeline reports its last command's status; pipefail, where supported, reports the failure" {
  # shellcheck disable=SC2016 # these expansions belong to the shell under test
  run_lab_c '"$1" 10 3 2>/dev/null | tail -n 1' sh "$DIR/emit.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "line 10" ]
  run_lab_c 'set -o pipefail'
  if [ "$status" -eq 0 ]; then
    # shellcheck disable=SC2016 # these expansions belong to the shell under test
    run_lab_c 'set -o pipefail; "$1" 10 3 2>/dev/null | tail -n 1' sh "$DIR/emit.sh"
    [ "$status" -eq 3 ]
    [ "$output" = "line 10" ]
  else
    [ "$status" -ne 0 ]
  fi
}

# ---------------------------------------------------------------------------
# agent-wrap: bounded output with the status kept

@test "agent-wrap keeps the exit status and elides the middle of long output, naming the full file" {
  mkdir "$BATS_TEST_TMPDIR/wrap"
  run_lab "$DIR/agent-wrap.sh" -b 3 -e 3 -d "$BATS_TEST_TMPDIR/wrap" -- "$DIR/emit.sh" 100 3
  [ "$status" -eq 3 ]
  expected=$(printf 'exit: 3\nline 1\nline 2\nline 3\n... 95 lines omitted (812 bytes total); full output: %s/output.txt\nline 99\nline 100\nwarn: emit finished' "$BATS_TEST_TMPDIR/wrap")
  [ "$output" = "$expected" ]
  full_lines=$(awk 'END { print NR }' "$BATS_TEST_TMPDIR/wrap/output.txt")
  [ "$full_lines" -eq 101 ]
}

@test "agent-wrap prints short output whole, stderr included, after the status line" {
  mkdir "$BATS_TEST_TMPDIR/wrap"
  run_lab "$DIR/agent-wrap.sh" -d "$BATS_TEST_TMPDIR/wrap" -- "$DIR/emit.sh" 2 0
  [ "$status" -eq 0 ]
  expected=$(printf 'exit: 0\nline 1\nline 2\nwarn: emit finished')
  [ "$output" = "$expected" ]
}

@test "agent-wrap gives the command end-of-file on stdin instead of a hang" {
  mkdir "$BATS_TEST_TMPDIR/wrap"
  # shellcheck disable=SC2016 # these expansions belong to the shell under test
  run_lab_c 'f=$1; shift; printf x | . "$f"' sh "$DIR/agent-wrap.sh" -d "$BATS_TEST_TMPDIR/wrap" -- cat
  [ "$status" -eq 0 ]
  [ "$output" = "exit: 0" ]
}

@test "agent-wrap reports a missing command as exit 127 and creates its own scratch directory" {
  # shellcheck disable=SC2016 # these expansions belong to the shell under test
  run_lab_c 'f=$1; shift; (. "$f"); echo "wrapper status: $?"' sh "$DIR/agent-wrap.sh" -b 0 -e 0 -- "$DIR/no-such-command" a b
  [ "$status" -eq 0 ]
  contains "$output" "exit: 127"
  contains "$output" "wrapper status: 127"
  contains "$output" "full output: $BATS_TEST_TMPDIR/agent-wrap."
  set -- "$BATS_TEST_TMPDIR"/agent-wrap.*/output.txt
  [ -f "$1" ]
}

@test "agent-wrap rejects bad usage with status 2 and a diagnostic on stderr only" {
  run_split "$DIR/agent-wrap.sh"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$ERR_TEXT" "agent-wrap: error: usage:"
  run_split "$DIR/agent-wrap.sh" -b abc -- true
  [ "$status" -eq 2 ]
  run_split "$DIR/agent-wrap.sh" -d "$BATS_TEST_TMPDIR/not-a-directory" -- true
  [ "$status" -eq 1 ]
  contains "$ERR_TEXT" "is not a directory"
}

# ---------------------------------------------------------------------------
# taskq: the output and error contract

@test "taskq with no arguments shows live state and the next command" {
  run_split "$DIR/taskq.sh"
  [ "$status" -eq 0 ]
  expected=$(printf "tasks: 5 total (open 3, closed 2)\nhelp: run \`taskq list --state open\` to list open tasks")
  [ "$output" = "$expected" ]
  [ -z "$ERR_TEXT" ]
}

@test "taskq list prints the count first and tab-separated rows, with nothing on stderr" {
  run_split "$DIR/taskq.sh" list --state open
  [ "$status" -eq 0 ]
  expected=$(printf 'count: 3 of 5 total\nid\tstate\ttitle\n1\topen\tFix auth bug\n3\topen\tTitle with "quotes" and back\\slash\n4\topen\tPlain')
  [ "$output" = "$expected" ]
  [ -z "$ERR_TEXT" ]
}

@test "taskq says so when nothing matches and still succeeds" {
  printf '1\topen\tOnly\n' >"$TASKQ_FILE"
  run_split "$DIR/taskq.sh" list --state closed
  [ "$status" -eq 0 ]
  expected=$(printf 'count: 0 of 1 total\nno tasks match state=closed')
  [ "$output" = "$expected" ]
  [ -z "$ERR_TEXT" ]
  run_split "$DIR/taskq.sh" list --state closed --json
  [ "$status" -eq 0 ]
  [ "$output" = '{"count":0,"total":1,"tasks":[]}' ]
}

@test "taskq --json is one document with quotes and backslashes escaped" {
  run_split "$DIR/taskq.sh" list --state closed --json
  [ "$status" -eq 0 ]
  [ "$output" = '{"count":2,"total":5,"tasks":[{"id":"2","state":"closed","title":"Add pagination"},{"id":"5","state":"closed","title":"Done item"}]}' ]
  run_split "$DIR/taskq.sh" list --state open --json
  [ "$status" -eq 0 ]
  contains "$output" '{"id":"3","state":"open","title":"Title with \"quotes\" and back\\slash"}'
  [ -z "$ERR_TEXT" ]
}

@test "taskq rejects an unknown flag, an invalid value and an unknown command with status 2 and stderr only" {
  run_split "$DIR/taskq.sh" list --stat closed
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  expected=$(printf 'taskq: error: unknown flag --stat for list\ntaskq: help: valid flags: --state open|closed, --json')
  [ "$ERR_TEXT" = "$expected" ]
  run_split "$DIR/taskq.sh" list --state 'done'
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  expected=$(printf 'taskq: error: invalid state "done"\ntaskq: help: valid states: open, closed')
  [ "$ERR_TEXT" = "$expected" ]
  run_split "$DIR/taskq.sh" frobnicate
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$ERR_TEXT" "taskq: error: unknown command frobnicate"
}

@test "taskq separates a runtime failure (1) from a usage error (2) and says how to fix it" {
  TASKQ_FILE=$BATS_TEST_TMPDIR/missing.tsv run_split "$DIR/taskq.sh" list
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  expected=$(printf 'taskq: error: cannot read the task file %s/missing.tsv\ntaskq: help: check that the path exists and is readable' "$BATS_TEST_TMPDIR")
  [ "$ERR_TEXT" = "$expected" ]
  unset TASKQ_FILE
  run_split "$DIR/taskq.sh" list
  [ "$status" -eq 2 ]
  contains "$ERR_TEXT" "taskq: error: TASKQ_FILE is not set"
}

@test "taskq close is idempotent: closing a closed task is a successful no-op, an unknown id is an error" {
  run_split "$DIR/taskq.sh" close 1
  [ "$status" -eq 0 ]
  [ "$output" = "task 1: closed" ]
  run_split "$DIR/taskq.sh" close 1
  [ "$status" -eq 0 ]
  [ "$output" = "task 1: already closed (no-op)" ]
  run_split "$DIR/taskq.sh" close 9
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  contains "$ERR_TEXT" "taskq: error: no task with id 9"
  run_split "$DIR/taskq.sh" list --state closed --json
  contains "$output" '"count":3'
  full_lines=$(awk 'END { print NR }' "$TASKS")
  [ "$full_lines" -eq 5 ]
  set -- "$TASKS".tmp.*
  [ ! -e "$1" ]
}

@test "taskq strips control characters from task text and from echoed input" {
  printf '1\topen\tbad %s[31mred\n' "$ESC" >"$TASKQ_FILE"
  run_split "$DIR/taskq.sh" list
  [ "$status" -eq 0 ]
  refute_contains "$output" "$ESC"
  contains "$output" "bad [31mred"
  run_split "$DIR/taskq.sh" list "--x${ESC}[31mred"
  [ "$status" -eq 2 ]
  refute_contains "$ERR_TEXT" "$ESC"
  long=$(awk 'BEGIN { for (i = 0; i < 500; i++) printf "a" }')
  run_split "$DIR/taskq.sh" list "--$long"
  [ "$status" -eq 2 ]
  [ "${#ERR_TEXT}" -lt 400 ]
}

@test "tab-separated rows cost fewer bytes than JSON for the same 200 tasks" {
  awk 'BEGIN { for (i = 1; i <= 200; i++) printf "%d\t%s\tTask number %d\n", i, (i % 3 ? "open" : "closed"), i }' >"$TASKQ_FILE"
  run_split "$DIR/taskq.sh" list
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "count: 200 of 200 total" ]
  tsv=${#output}
  run_split "$DIR/taskq.sh" list --json
  [ "$status" -eq 0 ]
  json=${#output}
  echo "200 tasks: tsv $tsv bytes, json $json bytes" >&3
  [ "$tsv" -lt "$json" ]
}
