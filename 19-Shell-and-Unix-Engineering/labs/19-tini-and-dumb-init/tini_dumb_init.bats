#!/usr/bin/env bats
# Tests for two small C models of tini and dumb-init, driven by drive.sh under the shell under test.
# The models keep the control flow of the real programs (see the header of each .c file); the real
# programs are Linux-oriented, so the lab does not download or run them.

setup_file() {
  local p
  mkdir -p "$BATS_FILE_TMPDIR/bin"
  for p in tini_model dumb_init_model sigprobe; do
    "${CC:-cc}" -std=gnu99 -O1 -Wall -Wextra -o "$BATS_FILE_TMPDIR/bin/$p" "$BATS_TEST_DIRNAME/$p.c"
  done
}

setup() {
  load ../lib/lab
  LAB_DIR=$BATS_TEST_DIRNAME
  BIN=$BATS_FILE_TMPDIR/bin
  W=$BATS_TEST_TMPDIR/w
  mkdir -p "$W"
  export LAB_SHELL="${LAB_SHELL:-sh}"
  # Feature detection: the tini model accepts -s only where PR_SET_CHILD_SUBREAPER exists.
  if "$BIN/tini_model" -s -- true >/dev/null 2>&1; then
    SUBREAPER=-s
  else
    SUBREAPER=
  fi
  DRIVE=$LAB_DIR/drive.sh
  TINI=$BIN/tini_model
  DUMB=$BIN/dumb_init_model
}

@test "the subreaper option exists exactly where the kernel has PR_SET_CHILD_SUBREAPER (Linux)" {
  case $(uname -s) in
    Linux) [ "$SUBREAPER" = -s ] ;;
    Darwin) [ -z "$SUBREAPER" ] ;;
    *) false ;;
  esac
}

@test "tini model: the child's exit status becomes the init's exit status" {
  lab_shell_words
  run_lab "$DRIVE" status "$TINI" -- "${LAB_SHELL_WORDS[@]}" -c 'exit 7'
  [ "$status" -eq 0 ]
  [[ $output == *"rc=7"* ]]
}

@test "tini and dumb-init models: a child killed by SIGKILL gives 128 + 9" {
  lab_shell_words
  # shellcheck disable=SC2016 # $$ belongs to the shell under test
  run_lab "$DRIVE" status "$TINI" -- "${LAB_SHELL_WORDS[@]}" -c 'kill -s KILL $$'
  [[ $output == *"rc=137"* ]]
  # shellcheck disable=SC2016 # $$ belongs to the shell under test
  run_lab "$DRIVE" status "$DUMB" -- "${LAB_SHELL_WORDS[@]}" -c 'kill -s KILL $$'
  [[ $output == *"rc=137"* ]]
}

@test "exec failure: tini maps ENOENT to 127 and EACCES to 126, dumb-init exits 2 for both" {
  : >"$W/not-executable"
  chmod 644 "$W/not-executable"
  run_lab "$DRIVE" status "$TINI" -- "$W/does-not-exist"
  [[ $output == *"rc=127"* ]]
  run_lab "$DRIVE" status "$TINI" -- "$W/not-executable"
  [[ $output == *"rc=126"* ]]
  run_lab "$DRIVE" status "$DUMB" -- "$W/does-not-exist"
  [[ $output == *"rc=2"* ]]
  run_lab "$DRIVE" status "$DUMB" -- "$W/not-executable"
  [[ $output == *"rc=2"* ]]
}

@test "tini model -e remaps one exit code to 0 and leaves the others alone" {
  lab_shell_words
  run_lab "$DRIVE" status "$TINI" -e 7 -- "${LAB_SHELL_WORDS[@]}" -c 'exit 7'
  [[ $output == *"rc=0"* ]]
  run_lab "$DRIVE" status "$TINI" -e 7 -- "${LAB_SHELL_WORDS[@]}" -c 'exit 8'
  [[ $output == *"rc=8"* ]]
}

@test "the child starts with an empty signal mask under both inits" {
  run_lab "$DRIVE" status "$TINI" -- "$BIN/sigprobe"
  [[ $output == *"blocked=0"* ]]
  run_lab "$DRIVE" status "$DUMB" -- "$BIN/sigprobe"
  [[ $output == *"blocked=0"* ]]
}

@test "tini puts the child in its own process group, dumb-init in its own session" {
  run_lab "$DRIVE" status "$TINI" -- "$BIN/sigprobe"
  [[ $output == *"pgid_is_pid=1"* ]]
  [[ $output == *"sid_is_pid=0"* ]]
  run_lab "$DRIVE" status "$DUMB" -- "$BIN/sigprobe"
  [[ $output == *"pgid_is_pid=1"* ]]
  [[ $output == *"sid_is_pid=1"* ]]
}

@test "dumb-init replaces an inherited SIG_IGN with the default, tini keeps it" {
  run_lab "$DRIVE" ignored "$TINI" -- "$BIN/sigprobe"
  [[ $output == *"ignored=USR1"* ]]
  run_lab "$DRIVE" ignored "$DUMB" -- "$BIN/sigprobe"
  [[ $output == *"ignored="$'\n'* ]]
  [[ $output != *"ignored=USR1"* ]]
}

@test "a signal sent to the init is forwarded to the child (TERM gives 143, HUP gives 129)" {
  run_lab "$DRIVE" signal "$W" TERM "$TINI"
  [[ $output == *"rc=143"* ]]
  mkdir "$W/dumb"
  run_lab "$DRIVE" signal "$W/dumb" TERM "$DUMB"
  [[ $output == *"rc=143"* ]]
  mkdir "$W/hup"
  run_lab "$DRIVE" signal "$W/hup" HUP "$TINI"
  [[ $output == *"rc=129"* ]]
  mkdir "$W/duhup"
  run_lab "$DRIVE" signal "$W/duhup" HUP "$DUMB"
  [[ $output == *"rc=129"* ]]
}

@test "tini default: SIGTERM reaches only the direct child, the shell's background job survives" {
  local fam want=alive
  fam=$(lab_shell_family)
  # tini puts its direct child in a new process group (pid == pgid), and non-interactive mksh
  # catches SIGTERM and calls kill(0, SIGTERM) when it leads its group, killing its own job.
  [ "$fam" = mksh ] && want=dead
  run_lab "$DRIVE" group "$W" "$want" "$TINI"
  [[ $output == *"rc=143"* ]]
  [[ $output == *"grand=$want"* ]]
}

@test "tini -g: SIGTERM goes to the whole process group, the background job dies" {
  run_lab "$DRIVE" group "$W" dead "$TINI" -g
  [[ $output == *"rc=143"* ]]
  [[ $output == *"grand=dead"* ]]
}

@test "dumb-init default: signals go to the child's process group, the background job dies" {
  run_lab "$DRIVE" group "$W" dead "$DUMB"
  [[ $output == *"rc=143"* ]]
  [[ $output == *"grand=dead"* ]]
}

@test "dumb-init --single-child: only the direct child is signalled, the background job survives" {
  run_lab "$DRIVE" group "$W" alive "$DUMB" -c
  [[ $output == *"rc=143"* ]]
  [[ $output == *"grand=alive"* ]]
}

@test "SIGTSTP under tini stops the child (its group is not orphaned) and not tini" {
  run_lab "$DRIVE" jobctl "$W" TSTP "$TINI"
  [[ $output == *"child=T"* ]]
  [[ $output == *"init=S"* ]]
}

@test "SIGTSTP under dumb-init is rewritten to SIGSTOP: the child and dumb-init both stop" {
  run_lab "$DRIVE" jobctl "$W" TSTP "$DUMB"
  [[ $output == *"child=T"* ]]
  [[ $output == *"init=T"* ]]
}

@test "dumb-init without the rewrite: the orphaned session discards SIGTSTP, only dumb-init stops" {
  run_lab "$DRIVE" jobctl "$W" TSTP "$DUMB" -r TSTP:TSTP
  [[ $output == *"child=S"* ]]
  [[ $output == *"init=T"* ]]
}

@test "orphans are reaped by the init only when it is PID 1 or a registered subreaper" {
  # The workload starts three jobs inside ( ... ). Most shells fork for the parentheses, so the jobs
  # are orphaned as soon as that subshell exits. ksh93u+m 1.0.10 runs the parenthesized list as a
  # virtual subshell without forking, so the jobs stay children of the workload until its exec'd
  # sleep exits; they are orphaned only then, and the subreaper reaps them all the same.
  local in_workload=no fam ver
  fam=$(lab_shell_family)
  ver=$(lab_shell_version)
  case $fam:$ver in
    ksh93:*93u+m*) in_workload=yes ;;
    *) ;;
  esac
  if [ -n "$SUBREAPER" ]; then
    # Linux: with -s the three orphaned sleeps are re-parented to the init and all reaped.
    run_lab "$DRIVE" reap "$W" "$TINI" -w "$SUBREAPER"
    if [ "$in_workload" = yes ]; then
      [[ $output == *"orphan_parent_is_init=no"* ]]
      [[ $output == *"orphan_parent_is_workload=yes"* ]]
    else
      [[ $output == *"orphan_parent_is_init=yes"* ]]
      [[ $output == *"orphan_parent_is_workload=no"* ]]
    fi
    [[ $output == *"rc=0"* ]]
    [[ $output == *"reaped=3"* ]]
    warned=$(grep -c "not running as PID 1" "$W/init.err" || true)
    [ "$warned" -eq 0 ]
    # Linux without -s: tini warns, and the orphans go to someone else.
    mkdir "$W/nos"
    run_lab "$DRIVE" reap "$W/nos" "$TINI" -w
    [[ $output == *"orphan_parent_is_init=no"* ]]
    [[ $output == *"orphan_parent_is_workload=$in_workload"* ]]
    [[ $output == *"reaped=0"* ]]
    warned=$(grep -c "isn't registered as a child subreaper" "$W/nos/init.err" || true)
    [ "$warned" -eq 1 ]
  else
    # No subreaper support (macOS): the orphans go to launchd, tini warns and reaps nothing.
    run_lab "$DRIVE" reap "$W" "$TINI" -w
    [[ $output == *"orphan_parent_is_init=no"* ]]
    [[ $output == *"orphan_parent_is_workload=$in_workload"* ]]
    [[ $output == *"reaped=0"* ]]
    warned=$(grep -c "Tini is not running as PID 1" "$W/init.err" || true)
    [ "$warned" -eq 1 ]
  fi
}

@test "without --, glibc's getopt() permutes and takes the child's -c as a tini option; musl and BSD do not" {
  unset POSIXLY_CORRECT
  lab_shell_words
  run_lab "$DRIVE" status "$TINI" "${LAB_SHELL_WORDS[@]}" -c 'exit 7'
  if getconf GNU_LIBC_VERSION >/dev/null 2>&1; then
    [[ $output == *"Usage:"* ]]
    [[ $output == *"rc=1"* ]]
  else
    [[ $output == *"rc=7"* ]]
  fi
  # dumb-init asks getopt_long for "+", so it never permutes: the child runs on every libc.
  run_lab "$DRIVE" status "$DUMB" "${LAB_SHELL_WORDS[@]}" -c 'exit 7'
  [[ $output == *"rc=7"* ]]
}
