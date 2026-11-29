#!/usr/bin/env bats
# Tests for the Unix Systems Questions note: each test proves one mechanism behind an interview answer.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/unix_probe.sh"
  export TMPDIR="$BATS_TEST_TMPDIR"
}

# expect_output LINE...: the probe output must be exactly these lines.
expect_output() {
  local expected
  expected=$(printf '%s\n' "$@")
  [ "$output" = "$expected" ]
}

build_sys_probe() {
  SYS="$BATS_TEST_TMPDIR/sys_probe"
  run "${CC:-cc}" -O1 -Wall -Wextra -Werror -o "$SYS" "$BATS_TEST_DIRNAME/sys_probe.c"
  [ "$status" -eq 0 ]
}

@test "an unknown probe mode is rejected with status 2" {
  run_lab "$PROBE" no-such-mode
  [ "$status" -eq 2 ]
  build_sys_probe
  run "$SYS" no-such-mode
  [ "$status" -eq 2 ]
}

@test "redirections apply left to right: '>f 2>&1' captures both streams, '2>&1 >f' sends stderr to the old stdout" {
  run_lab "$PROBE" redir-order
  [ "$status" -eq 0 ]
  expect_output \
    'stdout_then_dup_file=out,err,' \
    'stdout_then_dup_terminal=' \
    'dup_then_stdout_file=out,' \
    'dup_then_stdout_terminal=err,'
}

@test "a duplicated descriptor shares one file offset, a second open of the path gets its own" {
  run_lab "$PROBE" dup-offset
  [ "$status" -eq 0 ]
  expect_output 'dup_shares_offset=aaabbb' 'second_open_own_offset=bbb'
}

@test "an unlinked file stays readable through an open descriptor" {
  run_lab "$PROBE" unlink-open
  [ "$status" -eq 0 ]
  expect_output 'name_after_rm=gone' 'read_via_open_fd=payload'
}

@test "a hard link keeps the data alive after the first name is removed, a symlink dangles" {
  run_lab "$PROBE" links
  [ "$status" -eq 0 ]
  expect_output \
    'link_count_after_ln=2' \
    'link_count_after_rm=1' \
    'hard_link_content=x' \
    'symlink_is_link=yes' \
    'symlink_target_exists=no'
}

@test "O_APPEND moves the offset to the end before every write, a plain descriptor overwrites" {
  run_lab "$PROBE" append-vs-offset
  [ "$status" -eq 0 ]
  expect_output 'o_append_fd=111133' 'plain_fd=221133'
}

@test "the shell truncates an output redirection target before the command reads its input" {
  run_lab "$PROBE" truncate-before-run
  [ "$status" -eq 0 ]
  expect_output 'wc_count_written_to_input=0'
}

@test "rename replaces the name but an old reader keeps the old inode, in-place truncation hits the reader" {
  run_lab "$PROBE" rename-vs-truncate
  [ "$status" -eq 0 ]
  expect_output \
    'inode_follows_rename=yes' \
    'reader_opened_before_rename=old-contents' \
    'path_after_rename=new-contents' \
    'reader_after_in_place_truncate=<>'
}

@test "deleting a name needs write and search permission on the directory, not on the file" {
  run_lab "$PROBE" dir-perms
  [ "$status" -eq 0 ]
  local uid
  uid=$(id -u)
  if [ "$uid" -eq 0 ]; then
    expect_output \
      'readonly_file_in_writable_dir_removed=yes' \
      'file_in_readonly_dir_removed=yes' \
      'euid_is_root=yes'
  else
    expect_output \
      'readonly_file_in_writable_dir_removed=yes' \
      'file_in_readonly_dir_removed=no' \
      'euid_is_root=no'
  fi
}

@test "umask clears bits from the 0666 file and 0777 directory defaults" {
  run_lab "$PROBE" umask-modes
  [ "$status" -eq 0 ]
  expect_output \
    'mode_f077=-rw-------' \
    'mode_d077=drwx------' \
    'mode_f022=-rw-r--r--' \
    'mode_d022=drwxr-xr-x'
}

@test "the sticky bit shows as t in the mode string" {
  run_lab "$PROBE" sticky-bit
  [ "$status" -eq 0 ]
  expect_output 'mode_shared=drwxrwxrwt'
}

@test "a reader sees EOF only after every copy of the write end is closed" {
  run_lab "$PROBE" pipe-eof
  [ "$status" -eq 0 ]
  expect_output 'leak_order=bg-exit,eof-seen,' 'close_order=eof-seen,bg-exit,'
}

@test "whether the last pipeline stage assigns in the current shell depends on the shell" {
  run_lab "$PROBE" pipeline-subshell
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    # POSIX 2.13 allows either; these are the values measured in the matrix images and on macOS
    bash | dash | busybox | mksh | yash | posh | zsh-sh) expect_output 'last_stage_assignment=unchanged' ;;
    zsh | ksh93) expect_output 'last_stage_assignment=hello' ;;
    *) false ;;
  esac
}

@test "a child process or subshell cannot change the parent's cwd, variables or umask, and sees only exported variables" {
  run_lab "$PROBE" child-isolation
  [ "$status" -eq 0 ]
  expect_output \
    'cwd_after_subshell_cd_unchanged=yes' \
    'cwd_after_child_process_cd_unchanged=yes' \
    'subshell_variable_visible=unset' \
    'umask_after_subshell_unchanged=yes' \
    'exported_seen_by_child=yes' \
    'unexported_seen_by_child=unset'
}

@test "exec replaces the program image and keeps the process id" {
  run_lab "$PROBE" exec-same-pid
  [ "$status" -eq 0 ]
  expect_output 'exec_keeps_pid=yes'
}

@test "running an external command creates a new process whose parent is the shell" {
  run_lab "$PROBE" spawn-new-pid
  [ "$status" -eq 0 ]
  expect_output 'child_pid_differs=yes' 'child_ppid_is_parent=yes'
}

@test "kill -0 reports a live process and fails once the process is killed and reaped" {
  run_lab "$PROBE" kill-zero
  [ "$status" -eq 0 ]
  expect_output 'kill0_while_running=yes' 'kill0_after_reap=no'
}

@test "fork copies private memory on write but a shared mapping stays shared" {
  build_sys_probe
  run "$SYS" cow
  [ "$status" -eq 0 ]
  expect_output 'private_after_child_write=1' 'shared_mapping_after_child_write=2'
}

@test "a descriptor opened before fork shares its offset with the child, a path opened after does not" {
  build_sys_probe
  run "$SYS" fork-offset "$BATS_TEST_TMPDIR/offset.dat"
  [ "$status" -eq 0 ]
  expect_output 'shared_description=child-parent' 'separate_description=parld-'
}

@test "an exited child is a zombie that kill -0 still finds, until the parent waits" {
  build_sys_probe
  run "$SYS" zombie
  [ "$status" -eq 0 ]
  expect_output \
    'state_before_wait=Z' \
    'kill0_before_wait=0' \
    'exit_status_from_wait=7' \
    'state_after_wait=-' \
    'kill0_after_wait=-1 errno=ESRCH'
}

@test "RLIMIT_NOFILE of 16 allows descriptors 0 to 15 and open then fails with EMFILE" {
  build_sys_probe
  run "$SYS" emfile
  [ "$status" -eq 0 ]
  expect_output 'rlimit_nofile=16' 'preopen_plus_opened=16' 'errno=EMFILE'
}

@test "exec of an oversized argument list fails with E2BIG while a small one runs" {
  build_sys_probe
  run "$SYS" e2big
  [ "$status" -eq 0 ]
  expect_output \
    'big_exec_child_status=126' \
    'small_exec_child_status=0' \
    'sysconf_arg_max_positive=yes'
}
