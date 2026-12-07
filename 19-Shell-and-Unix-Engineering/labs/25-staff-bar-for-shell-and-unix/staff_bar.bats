#!/usr/bin/env bats
# Tests for the staff-bar probes: status propagation, atomic publish, locking, trap deferral,
# the exec argument limit, and unguarded input. Every probe runs under the shell under test.

setup() {
  load ../lib/lab
  LAB="$BATS_TEST_DIRNAME"
}

# --- status propagation ---------------------------------------------------------------------

@test "a pipeline without pipefail reports only the last command's status" {
  run_lab "$LAB/status.sh" pipeline
  [ "$status" -eq 0 ]
  [ "$output" = "pipeline:0" ]
}

@test "pipefail makes the failure of an earlier stage visible, where the shell supports it" {
  run_lab_c '(set -o pipefail) 2>/dev/null'
  supported=$status
  run_lab "$LAB/status.sh" pipefail
  [ "$status" -eq 0 ]
  if [ "$supported" -eq 0 ]; then
    [ "$output" = "pipefail:1" ]
  else
    [ "$output" = "pipefail:unsupported" ]
  fi
}

@test "set -e is ignored inside a function called from an if, so the function runs on" {
  run_lab "$LAB/status.sh" errexit-function
  [ "$status" -eq 0 ]
  [ "$output" = $'reached\nf:ok' ]
}

@test "set -e does not fire for a failing subshell on the left of a pipe" {
  run_lab "$LAB/status.sh" errexit-subshell
  [ "$status" -eq 0 ]
  [ "$output" = "two" ]
}

@test "a failed AND list is exempt at top level but ends the script as a function's last command, except in posh" {
  run_lab "$LAB/status.sh" errexit-andlist
  case $(lab_shell_family) in
    # posh 0.14.1 exempts a failed && list from errexit even as a function's final command.
    posh)
      [ "$status" -eq 0 ]
      [ "$output" = $'continued\nsurvived' ]
      ;;
    bash | zsh | zsh-sh | dash | ksh93 | mksh | yash | busybox)
      [ "$status" -ne 0 ]
      [ "$output" = "continued" ]
      ;;
    *) false ;;
  esac
}

@test "export and a command-substitution assignment report different statuses" {
  run_lab "$LAB/status.sh" mask
  [ "$status" -eq 0 ]
  [ "$output" = $'plain:1\nexport:0' ]
}

# --- atomic publish -------------------------------------------------------------------------

@test "an in-place rewrite changes what an open reader sees and keeps the inode" {
  run_lab "$LAB/publish.sh" inplace "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = "reader-saw=NEW inode-changed=no final=NEW" ]
}

@test "a temp-file rename gives an open reader the complete old file and leaves no temp file" {
  run_lab "$LAB/publish.sh" atomic "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = "reader-saw=old-config-line inode-changed=yes final=NEW" ]
  left=$(ls "$BATS_TEST_TMPDIR")
  [ "$left" = config ]
}

# --- locking --------------------------------------------------------------------------------

@test "mkdir admits exactly one holder" {
  run_lab "$LAB/lock.sh" acquire "$BATS_TEST_TMPDIR/l.d"
  [ "$status" -eq 0 ]
  [ "$output" = acquired ]
  run_lab "$LAB/lock.sh" acquire "$BATS_TEST_TMPDIR/l.d"
  [ "$status" -eq 1 ]
  [ "$output" = busy ]
}

@test "check reports free, held by a live pid, and stale for a dead owner" {
  run_lab "$LAB/lock.sh" check "$BATS_TEST_TMPDIR/none.d"
  [ "$output" = free ]
  mkdir "$BATS_TEST_TMPDIR/live.d"
  echo "$$" >"$BATS_TEST_TMPDIR/live.d/pid"
  run_lab "$LAB/lock.sh" check "$BATS_TEST_TMPDIR/live.d"
  [ "$output" = "held:$$" ]
  # the acquiring script has exited, so the pid it recorded no longer exists
  run_lab "$LAB/lock.sh" acquire "$BATS_TEST_TMPDIR/dead.d"
  run_lab "$LAB/lock.sh" check "$BATS_TEST_TMPDIR/dead.d"
  case $output in
    stale:[0-9]*) ;;
    *) false ;;
  esac
}

@test "a noclobber create succeeds once, then fails and leaves the file's content alone" {
  run_lab "$LAB/lock.sh" create "$BATS_TEST_TMPDIR/f.lock"
  [ "$status" -eq 0 ]
  [ "$output" = created ]
  echo keep >"$BATS_TEST_TMPDIR/f.lock"
  run_lab "$LAB/lock.sh" create "$BATS_TEST_TMPDIR/f.lock"
  [ "$status" -eq 1 ]
  [ "$output" = exists ]
  kept=$(cat "$BATS_TEST_TMPDIR/f.lock")
  [ "$kept" = keep ]
}

@test "the >| operator overrides noclobber, so it cannot be a lock" {
  echo keep >"$BATS_TEST_TMPDIR/f.lock"
  run_lab "$LAB/lock.sh" force "$BATS_TEST_TMPDIR/f.lock"
  [ "$status" -eq 0 ]
  [ "$output" = overwritten ]
  [ ! -s "$BATS_TEST_TMPDIR/f.lock" ]
}

# --- traps and signals ----------------------------------------------------------------------

@test "a TERM trap waits for a foreground child, which is gone when the trap runs" {
  run_lab "$LAB/drive.sh" foreground "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = "trap-saw=child-gone status=143" ]
}

@test "wait returns for a trapped signal while the background child is still alive" {
  run_lab "$LAB/drive.sh" wait "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = "trap-saw=child-alive status=143" ]
}

# --- limits ---------------------------------------------------------------------------------

@test "one 4 MiB argument cannot be exec'd but passes through a builtin" {
  run_lab "$LAB/argmax.sh" e2big
  [ "$status" -eq 0 ]
  [ "$output" = "small=0 large-failed=yes builtin-bytes=4194304" ]
}

@test "xargs delivers 200000 arguments intact in more than one invocation" {
  run_lab "$LAB/argmax.sh" xargs
  [ "$status" -eq 0 ]
  [ "$output" = "args=200000 batched=yes" ]
}

# --- untrusted input ------------------------------------------------------------------------

@test "an empty variable before a slash-star glob expands to the root directory" {
  run_lab "$LAB/input.sh" empty-glob
  [ "$status" -eq 0 ]
  [ "$output" = "expands-to-root count-over-3=yes" ]
}

@test "the :? guard ends the shell before the glob runs" {
  run_lab "$LAB/input.sh" guarded
  [ "$status" -ne 0 ]
  [[ $output != *reached* ]]
}

@test "a file named -n is an option to cat star but a file to cat dot-slash-star" {
  run_lab "$LAB/input.sh" option "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  unsafe=${output#*"--- cat *"$'\n'}
  unsafe=${unsafe%%"--- cat ./*"*}
  safe=${output#*"--- cat ./*"$'\n'}
  [ "$safe" = $'x\nline1' ]
  [[ $unsafe == *1*line1* ]]
  [[ $unsafe != *x* ]]
}

# --- usage ----------------------------------------------------------------------------------

@test "every probe rejects an unknown mode with status 2" {
  for script in status argmax input lock cleanup; do
    run_lab "$LAB/$script.sh" no-such-mode "$BATS_TEST_TMPDIR"
    [ "$status" -eq 2 ]
  done
  run_lab "$LAB/publish.sh" no-such-mode "$BATS_TEST_TMPDIR"
  [ "$status" -eq 2 ]
}

# --- shell-specific names -------------------------------------------------------------------

@test "assigning to the variable path breaks command lookup in native zsh only" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'path=/nonexistent; command -v ls >/dev/null 2>&1'
  case $(lab_shell_family) in
    bash | dash | ksh93 | mksh | yash | busybox | posh | zsh-sh) [ "$status" -eq 0 ] ;;
    zsh) [ "$status" -ne 0 ] ;;
    *) false ;;
  esac
}

@test "assigning to the variable status is an error in native zsh only" {
  run_lab_c 'status=1; echo ok'
  case $(lab_shell_family) in
    bash | dash | ksh93 | mksh | yash | busybox | posh | zsh-sh) [ "$status" -eq 0 ] && [ "$output" = ok ] ;;
    zsh) [ "$status" -ne 0 ] ;;
    *) false ;;
  esac
}
