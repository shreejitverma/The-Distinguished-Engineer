#!/usr/bin/env bats
# Tests for glossary-probe.sh: each test computes the fact behind a glossary entry and fails if that fact is absent.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/glossary-probe.sh"
  export TMPDIR="$BATS_TEST_TMPDIR"
}

# bash follows POSIX special built-in rules only in POSIX mode; print yes or no for the shell under test.
# It runs in a command substitution so it never overwrites the status and output of a bats run.
posix_mode() {
  lab_shell_words
  if "${LAB_SHELL_WORDS[@]}" -c "[ -o posix ]" 2>/dev/null; then
    echo yes
  else
    echo no
  fi
}

@test "status: 127 not found, 126 not executable, exit N passes through, a signal adds a shell-specific base" {
  run_lab "$PROBE" status
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | posh | mksh) [ "$output" = "notexec=126 notfound=127 killed=137 plain=3" ] ;;
    ksh93) [ "$output" = "notexec=126 notfound=127 killed=265 plain=3" ] ;;
    yash) [ "$output" = "notexec=126 notfound=127 killed=393 plain=3" ] ;;
    *) false ;;
  esac
}

@test "params: unset, empty and set are different states and the colon forms merge unset with empty" {
  run_lab "$PROBE" params
  [ "$status" -eq 0 ]
  [ "$output" = "u-=d u:-=d e-=[] e:-=d u+=[] e+=s e:+=[] len=0" ]
}

@test "fields: only unquoted expansions split, and a quoted at-sign keeps one field per parameter" {
  run_lab "$PROBE" fields
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "$output" = "unquoted=1 quoted=1 at=2 star=1 empty_at=1 colon=1" ] ;; # native zsh never splits parameter results
    bash | zsh-sh | dash | busybox | posh | mksh | ksh93 | yash) [ "$output" = "unquoted=2 quoted=1 at=2 star=1 empty_at=1 colon=3" ] ;;
    *) false ;;
  esac
}

@test "assign: a prefix assignment survives a special built-in where the shell follows POSIX" {
  posix=$(posix_mode)
  run_lab "$PROBE" assign SPECIAL
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash)
      if [ "$posix" = yes ]; then
        [ "$output" = "SPECIAL v=1" ]
      else
        [ "$output" = "SPECIAL v=unset" ]
      fi
      ;;
    zsh) [ "$output" = "SPECIAL v=unset" ] ;;
    zsh-sh | dash | busybox | posh | mksh | ksh93 | yash) [ "$output" = "SPECIAL v=1" ] ;;
    *) false ;;
  esac
}

@test "assign: a prefix assignment never survives a regular built-in" {
  run_lab "$PROBE" assign REGULAR
  [ "$status" -eq 0 ]
  [ "$output" = "REGULAR v=unset" ]
}

@test "abort: an error in a special built-in ends a non-interactive shell where the shell follows POSIX" {
  posix=$(posix_mode)
  run_lab "$PROBE" abort SPECIAL
  case $(lab_shell_family) in
    bash)
      if [ "$posix" = yes ]; then
        [ "$output" = "before" ]
      else
        [ "$output" = "$(printf 'before\nafter')" ]
      fi
      ;;
    # mksh R59c and posh 0.14.1 keep the special assignment but do not exit at a failing dot (measured in the matrix images).
    zsh | posh | mksh) [ "$output" = "$(printf 'before\nafter')" ] ;;
    zsh-sh | dash | busybox | ksh93 | yash) [ "$output" = "before" ] ;;
    *) false ;;
  esac
}

@test "abort: the same kind of error in a regular built-in never ends the shell" {
  run_lab "$PROBE" abort REGULAR
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'before\nafter')" ]
}

@test "ids: a subshell keeps the shell's pid in dollar-dollar and a child process gets its own" {
  run_lab "$PROBE" ids
  [ "$status" -eq 0 ]
  [ "$output" = "subshell_pid_same=yes child_pid=different" ]
}

@test "fd: a duplicated descriptor shares an offset and an independent open does not" {
  run_lab "$PROBE" fd
  [ "$status" -eq 0 ]
  [ "$output" = "fd3=one dup_fd4=two open_fd5=one" ]
}

@test "links: a hard link shares the inode and survives removal, a symlink dangles" {
  run_lab "$PROBE" links
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'hard_inode=same\nsoft=symlink hard=not-symlink after_rm_hard=alive soft=dangling soft_entry=still-a-link')" ]
}

@test "fifo: a named pipe is a file type that test -p sees and test -f does not" {
  run_lab "$PROBE" fifo
  [ "$status" -eq 0 ]
  [ "$output" = "fifo=yes regular=no" ]
}

@test "env: only exported variables and the command's own prefix assignments reach a child" {
  run_lab "$PROBE" env
  [ "$status" -eq 0 ]
  [ "$output" = "count=2 names=exported=2 prefix=3 after_prefix=unset" ]
}

@test "reserved: a quoted reserved word is a command name, a quoted built-in name still runs" {
  run_lab "$PROBE" reserved
  [ "$status" -eq 0 ]
  [ "$output" = "quoted_if=127 quoted_true=0 bare_if=0" ]
}

@test "zombie: an exited, never-waited child is in state Z until its parent goes away" {
  run_lab "$PROBE" zombie
  [ "$status" -eq 0 ]
  [ "$output" = "while_parent_lives=Z after_parent_exits=reaped" ]
}

@test "orphan: a child whose parent exits gets a different parent pid" {
  run_lab "$PROBE" orphan
  [ "$status" -eq 0 ]
  [ "$output" = "reparented=yes" ]
}

@test "usage: an unknown mode or kind exits 2" {
  run_lab "$PROBE" nonsense
  [ "$status" -eq 2 ]
  run_lab "$PROBE" assign BOGUS
  [ "$status" -eq 2 ]
}
