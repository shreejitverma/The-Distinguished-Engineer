#!/usr/bin/env bats
# Lab for the lsof note: every script runs under the shell under test (LAB_SHELL); lsof itself
# is the real lsof-org program, so a missing or foreign lsof (for example BusyBox's applet) fails.

setup_file() {
  "${CC:-cc}" -Wall -Wextra -Werror -O1 -o "$BATS_FILE_TMPDIR/holder" "$BATS_TEST_DIRNAME/holder.c"
}

setup() {
  load ../lib/lab
  LAB="$BATS_TEST_DIRNAME"
  HOLDER="$BATS_FILE_TMPDIR/holder"
  export TMPDIR="$BATS_TEST_TMPDIR"
  # A Linux-style /proc/PID/fd directory is the feature lsof's Linux dialect is built on.
  if [ -d /proc/self/fd ]; then HAS_PROC=1; else HAS_PROC=0; fi
}

@test "lsof here is the lsof-org program and reports a revision" {
  run_lab_c 'lsof -v 2>&1 | grep "revision:" | head -n 1'
  [ "$status" -eq 0 ]
  case $output in
    *"revision: 4."[0-9]*) ;;
    *) false ;;
  esac
}

@test "-Q is rejected (exit 1) before lsof 4.95.0 and makes a missing pid exit 0 from 4.95.0" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'rev=$(lsof -v 2>&1 | awk "/revision:/ { print \$2; exit }")
    want=$(echo "$rev" | awk -F. "{ if (\$1 > 4 || (\$1 == 4 && \$2 >= 95)) print \"accepted 0\"; else print \"rejected 1\" }")
    out=$(lsof -Q -p 99999999 2>&1); st=$?
    case $out in *"illegal option"*) got="rejected $st" ;; *) got="accepted $st" ;; esac
    echo "want=$want got=$got"'
  [ "$status" -eq 0 ]
  case $output in
    "want=rejected 1 got=rejected 1" | "want=accepted 0 got=accepted 0") ;;
    *) false ;;
  esac
}

@test "a process with no match exits 1 and prints nothing" {
  run_lab_c 'lsof -p 99999999; echo "status=$?"'
  [ "$status" -eq 0 ]
  [ "$output" = "status=1" ]
}

@test "descriptors the shell opened show up with mode letters r, w, u" {
  run_lab "$LAB/fd-self.sh" "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  expected='fd=3 access=r type=REG name=in
fd=4 access=w type=REG name=out
fd=5 access=u type=REG name=rw'
  [ "$output" = "$expected" ]
}

@test "the offset is shared with a child: lsof -o -F o reports 0t5 after a child read 5 bytes" {
  run_lab "$LAB/fd-offset.sh" "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  expected='lsof-offset=0t5
rest=[ world]'
  [ "$output" = "$expected" ]
}

@test "lsof -t finds the one process that holds a file and exits 1 once it is gone" {
  : >"$BATS_TEST_TMPDIR/held"
  run_lab "$LAB/holders.sh" "$BATS_TEST_TMPDIR/held"
  [ "$status" -eq 0 ]
  expected='holder-is-job=yes
status-while-held=0
status-after-release=1'
  [ "$output" = "$expected" ]
}

@test "lsof -t prints two pids on two lines; native zsh does not split the variable" {
  : >"$BATS_TEST_TMPDIR/held2"
  run_lab "$LAB/pid-list.sh" "$BATS_TEST_TMPDIR/held2"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      expected='lsof-lines=2
via-variable=2
via-substitution=2'
      ;;
    zsh)
      expected='lsof-lines=2
via-variable=1
via-substitution=2'
      ;;
    *) false ;;
  esac
  [ "$output" = "$expected" ]
}

@test "-F output escapes a newline as backslash-n and a backslash as two backslashes" {
  run_lab "$LAB/fields.sh" "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  expected='name=a\nb c\\d
output-lines=3'
  [ "$output" = "$expected" ]
}

@test "a process holding 50 extra descriptors shows exactly 53 numeric fds" {
  run_lab "$LAB/holder-probe.sh" "$HOLDER" fds 50
  [ "$status" -eq 0 ]
  if [ "$HAS_PROC" = 1 ]; then
    expected='lsof-numeric-fds=53
proc-fds=53'
  else
    expected='lsof-numeric-fds=53'
  fi
  [ "$output" = "$expected" ]
}

@test "+L1 finds a deleted 1 MiB file by link count; /proc exposes it on Linux" {
  run_lab "$LAB/holder-probe.sh" "$HOLDER" unlinked 1048576
  [ "$status" -eq 0 ]
  if [ "$HAS_PROC" = 1 ]; then
    expected='size=1048576
link-count=0
lsof-name-deleted=yes
named-in-dir=no
proc-link-deleted=yes
recovered-bytes=1048576'
  else
    expected='size=1048576
link-count=0
lsof-name-deleted=no
named-in-dir=no'
  fi
  [ "$output" = "$expected" ]
}

@test "-iTCP:PORT -sTCP:LISTEN names the listener, and -a ANDs where the default ORs" {
  run_lab "$LAB/holder-probe.sh" "$HOLDER" listen
  [ "$status" -eq 0 ]
  expected='listener-found-by-port=yes
name=127.0.0.1:PORT
and-files=1
or-lists-more=yes'
  [ "$output" = "$expected" ]
}
