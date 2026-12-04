#!/usr/bin/env bats
# Tests for command hashing: what each shell remembers, when it forgets, and what a stale entry does.
# The portable probe is hash-probe.sh; bash's extensions are in bash-hash-probe.sh.
# Families this file asserts: bash, zsh, zsh-sh, dash, busybox, mksh, ksh93, yash, posh.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/hash-probe.sh"
  BASHPROBE="$BATS_TEST_DIRNAME/bash-hash-probe.sh"
  D="$BATS_TEST_TMPDIR"
  family=$(lab_shell_family)
  version=$(lab_shell_version)
}

# want LINE...: set expected to the lines the probes should print, joined with newlines.
want() {
  expected=$(printf '%s\n' "$@")
}

# detect_posix: set posix=yes when the bash under test is in POSIX mode (for example macOS /bin/sh), else no.
# It calls `run`, so call it before the probe whose output a test checks.
detect_posix() {
  posix=no
  if [ "$family" = bash ]; then
    run_lab_c '[ -o posix ]'
    if [ "$status" -eq 0 ]; then
      posix=yes
    fi
  fi
}

@test "an executed command is listed by hash and hash -r forgets it" {
  run_lab "$PROBE" listed "$D"
  [ "$status" -eq 0 ]
  case $family in
    bash | zsh | zsh-sh | dash | busybox | mksh | ksh93 | yash)
      want hash_utility=present listed=yes listed_after_hash_r=no
      [ "$output" = "$expected" ]
      ;;
    posh) # posh 0.14.1 has no hash utility and keeps no table
      want hash_utility=absent listed=n/a listed_after_hash_r=n/a
      [ "$output" = "$expected" ]
      ;;
    *) false ;;
  esac
}

@test "a command added earlier in PATH is ignored while the old location is remembered" {
  run_lab "$PROBE" shadow "$D" none
  [ "$status" -eq 0 ]
  case $family in
    bash | zsh | zsh-sh | dash | busybox | mksh | yash) # the remembered location wins
      want first=tool-A second=tool-A
      [ "$output" = "$expected" ]
      ;;
    ksh93 | posh) # ksh93 walks PATH again on every command, posh keeps no table
      want first=tool-A second=tool-S
      [ "$output" = "$expected" ]
      ;;
    *) false ;;
  esac
}

@test "hash -r makes the earlier PATH entry visible" {
  run_lab "$PROBE" shadow "$D" hashr
  [ "$status" -eq 0 ]
  case $family in
    bash | zsh | zsh-sh | dash | busybox | mksh | ksh93 | yash | posh)
      want first=tool-A second=tool-S
      [ "$output" = "$expected" ]
      ;;
    *) false ;;
  esac
}

@test "assigning PATH, even to its own value, makes the earlier PATH entry visible" {
  run_lab "$PROBE" shadow "$D" pathassign
  [ "$status" -eq 0 ]
  case $family in
    bash | zsh | zsh-sh | dash | busybox | mksh | ksh93 | yash | posh)
      want first=tool-A second=tool-S
      [ "$output" = "$expected" ]
      ;;
    *) false ;;
  esac
}

# want_stale_for_others: the expectation of every shell except bash for `hash-probe.sh stale`.
# They all search again after the remembered file vanished and ignore the HOW argument.
# What differs is whether the old entry stays in the table: dash, BusyBox ash and zsh run the next
# PATH copy without repairing it, mksh, ksh93 and yash replace it, posh has no table.
want_stale_for_others() {
  case $family in
    zsh | zsh-sh | dash | busybox) want first=tool-A ran=B status=0 stale_entry_kept=yes ;;
    mksh | ksh93 | yash) want first=tool-A ran=B status=0 stale_entry_kept=no ;;
    posh) want first=tool-A ran=B status=0 stale_entry_kept=n/a ;;
    *) false ;;
  esac
}

@test "a deleted remembered file: bash fails with 127, every other shell searches again" {
  detect_posix
  run_lab "$PROBE" stale "$D" default
  [ "$status" -eq 0 ]
  case $family in
    bash)
      if [ "$posix" = yes ]; then
        want first=tool-A ran=B status=0 stale_entry_kept=no
      else
        want first=tool-A ran=none status=127 stale_entry_kept=yes
      fi
      ;;
    *) want_stale_for_others ;;
  esac
  [ "$output" = "$expected" ]
}

@test "bash shopt -s checkhash restores the POSIX re-search" {
  run_lab "$PROBE" stale "$D" checkhash
  [ "$status" -eq 0 ]
  case $family in
    bash) want first=tool-A ran=B status=0 stale_entry_kept=no ;;
    *) want_stale_for_others ;;
  esac
  [ "$output" = "$expected" ]
}

@test "bash in POSIX mode re-searches a deleted remembered file" {
  run_lab "$PROBE" stale "$D" posix
  [ "$status" -eq 0 ]
  case $family in
    bash) want first=tool-A ran=B status=0 stale_entry_kept=no ;;
    *) want_stale_for_others ;;
  esac
  [ "$output" = "$expected" ]
}

@test "only lookups made in the shell that later asks reach its table" {
  run_lab "$PROBE" contexts "$D"
  [ "$status" -eq 0 ]
  case $family in
    bash | zsh | zsh-sh | mksh | yash)
      want plain=yes group=yes subshell=no cmdsub=no pipeline=no background=no
      [ "$output" = "$expected" ]
      ;;
    dash | busybox) # prehash() looks up every pipeline stage before the fork
      want plain=yes group=yes subshell=no cmdsub=no pipeline=yes background=no
      [ "$output" = "$expected" ]
      ;;
    ksh93)
      case $version in
        *93u+m*)
          want plain=yes group=yes subshell=no cmdsub=no pipeline=no background=no
          [ "$output" = "$expected" ]
          ;;
        *) # ksh93u+ 2012 runs a subshell in the parent process and shares the table
          want plain=yes group=yes subshell=yes cmdsub=yes pipeline=no background=no
          [ "$output" = "$expected" ]
          ;;
      esac
      ;;
    posh)
      want plain=n/a group=n/a subshell=n/a cmdsub=n/a pipeline=n/a background=n/a
      [ "$output" = "$expected" ]
      ;;
    *) false ;;
  esac
}

@test "a PATH assignment prefix bypasses the remembered location without disturbing it" {
  run_lab "$PROBE" temppath "$D"
  [ "$status" -eq 0 ]
  case $family in
    bash | zsh | zsh-sh | dash | busybox | mksh | ksh93 | yash | posh)
      want plain=tool-A with_prefix=tool-B after_prefix=tool-A
      [ "$output" = "$expected" ]
      ;;
    *) false ;;
  esac
}

@test "bash counts hits, and lookups through type, hash -t and command -v count too" {
  run_lab "$BASHPROBE" hits "$D"
  [ "$status" -eq 0 ]
  case $family in
    bash)
      want bash=yes after_1_run=1 after_3_runs=3 after_type=4 after_hash_t=5 \
        after_command_v=6 after_hash_name=0 after_run_after_hash_name=1
      [ "$output" = "$expected" ]
      ;;
    zsh | zsh-sh | dash | busybox | mksh | ksh93 | yash | posh) [ "$output" = bash=no ] ;;
    *) false ;;
  esac
}

@test "bash rechecks ./name when a remembered entry was found after . in PATH" {
  run_lab "$BASHPROBE" chkdot "$D"
  [ "$status" -eq 0 ]
  case $family in
    bash)
      want bash=yes "entry=$D/A/tool" before_dot_copy=tool-A with_dot_copy=tool-DOT \
        after_dot_copy_removed=tool-A
      [ "$output" = "$expected" ]
      ;;
    zsh | zsh-sh | dash | busybox | mksh | ksh93 | yash | posh) [ "$output" = bash=no ] ;;
    *) false ;;
  esac
}

@test "BASH_CMDS reads and writes the table, and unsetting an element does not remove the entry" {
  run_lab "$BASHPROBE" cmds "$D"
  [ "$status" -eq 0 ]
  case $family in
    bash)
      case $version in
        3.*) # BASH_CMDS arrived in bash 4.0
          want bash=yes cmds=unsupported
          ;;
        *)
          want bash=yes "read=$D/A/tool" inserted=/bin/echo after_unset=/bin/echo
          ;;
      esac
      [ "$output" = "$expected" ]
      ;;
    zsh | zsh-sh | dash | busybox | mksh | ksh93 | yash | posh) [ "$output" = bash=no ] ;;
    *) false ;;
  esac
}

@test "hash -p stores a location without checking that it exists" {
  detect_posix
  run_lab "$BASHPROBE" pin "$D"
  [ "$status" -eq 0 ]
  case $family in
    bash)
      if [ "$posix" = yes ]; then
        msg=notfound # POSIX mode stats the remembered file and searches again
      else
        msg=enoent
      fi
      # bash execs /bin/echo with argv[0] set to the hashed name; a BusyBox /bin/echo (Alpine)
      # dispatches on argv[0] and has no applet called myecho.
      case $(readlink /bin/echo 2>/dev/null) in
        *busybox) pinned='run_pinned=myecho: applet not found' ;;
        *) pinned=run_pinned=pinned ;;
      esac
      want bash=yes pin_status=0 "entry=$D/nonexistent" run_status=127 "run_message=$msg" "$pinned"
      [ "$output" = "$expected" ]
      ;;
    zsh | zsh-sh | dash | busybox | mksh | ksh93 | yash | posh) [ "$output" = bash=no ] ;;
    *) false ;;
  esac
}

@test "hash -l prints commands that rebuild the table" {
  run_lab "$BASHPROBE" reuse "$D"
  [ "$status" -eq 0 ]
  case $family in
    bash)
      want bash=yes "listing=builtin hash -p $D/A/tool tool" "after_flush=not found" \
        "after_reload=$D/A/tool"
      [ "$output" = "$expected" ]
      ;;
    zsh | zsh-sh | dash | busybox | mksh | ksh93 | yash | posh) [ "$output" = bash=no ] ;;
    *) false ;;
  esac
}

@test "set +h disables the table and makes hash report it" {
  run_lab "$BASHPROBE" disabled "$D"
  [ "$status" -eq 0 ]
  case $family in
    bash)
      want bash=yes hash_status=1 "hash_message=hashing disabled" enabled_again=1
      [ "$output" = "$expected" ]
      ;;
    zsh | zsh-sh | dash | busybox | mksh | ksh93 | yash | posh) [ "$output" = bash=no ] ;;
    *) false ;;
  esac
}

@test "bash hash ignores builtins and names with a slash, fails on an unknown name" {
  detect_posix
  run_lab "$BASHPROBE" edge "$D"
  [ "$status" -eq 0 ]
  case $family in
    bash)
      if [ "$posix" = yes ]; then
        want bash=yes unknown_status=1 builtin_status=0 slash_status=0 table_now=
      else
        want bash=yes unknown_status=1 builtin_status=0 slash_status=0 "table_now=hash: hash table empty"
      fi
      [ "$output" = "$expected" ]
      ;;
    zsh | zsh-sh | dash | busybox | mksh | ksh93 | yash | posh) [ "$output" = bash=no ] ;;
    *) false ;;
  esac
}

@test "hash -r run by an external process cannot touch this shell's table" {
  run_lab "$PROBE" child "$D"
  [ "$status" -eq 0 ]
  case $family in
    bash | zsh | zsh-sh | dash | busybox | mksh | ksh93 | yash)
      want listed_before=yes listed_after_child_hash_r=yes
      [ "$output" = "$expected" ]
      ;;
    posh)
      want listed_before=n/a listed_after_child_hash_r=n/a
      [ "$output" = "$expected" ]
      ;;
    *) false ;;
  esac
}
