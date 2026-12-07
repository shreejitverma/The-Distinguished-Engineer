#!/usr/bin/env bats
# Tests for userland_map.sh: where GNU, BSD (macOS), BusyBox, and uutils utilities differ.
# The userland is a property of PATH, so these tests branch on the flavor of each tool, not on
# the shell family; the shell under test (LAB_SHELL) only has to run the probe.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/userland_map.sh"
}

# flavor_of TOOL: the probe's own classification, computed outside the shell under test.
flavor_of() {
  "$PROBE" flavor "$1"
}

# shim NAME LINES: put a fake NAME first on PATH that prints LINES (one per argument) on stdout.
shim() {
  local name=$1
  shift
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  {
    echo '#!/bin/sh'
    printf 'echo "%s"\n' "$@"
  } >"$BATS_TEST_TMPDIR/bin/$name"
  chmod +x "$BATS_TEST_TMPDIR/bin/$name"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

@test "the flavor comes from the tool's own banner, not from uname" {
  shim sed 'sed (GNU sed) 4.9'
  run_lab "$PROBE" flavor sed
  [ "$status" -eq 0 ]
  [ "$output" = gnu ]
  shim sed 'BusyBox v1.37.0 (2025-01-01 00:00:00 UTC) multi-call binary.' 'Usage: sed [-i[SFX]] SCRIPT [FILE]...'
  run_lab "$PROBE" flavor sed
  [ "$output" = busybox ]
  shim sed 'sed (uutils coreutils) 0.12.0'
  run_lab "$PROBE" flavor sed
  [ "$output" = uutils ]
  shim sed 'usage: sed script [-EHalnru] [-i extension] [file ...]'
  run_lab "$PROBE" flavor sed
  [ "$output" = bsd ]
  shim sed 'something unrecognizable'
  run_lab "$PROBE" flavor sed
  [ "$output" = unknown ]
}

@test "the userland flavor does not depend on the shell under test" {
  for tool in sed find base64; do
    expected=$(flavor_of "$tool")
    run_lab "$PROBE" flavor "$tool"
    [ "$status" -eq 0 ]
    [ "$output" = "$expected" ]
    case $output in
      gnu | bsd | busybox) ;;
      *) false ;;
    esac
  done
}

@test "sed -i: GNU and BusyBox take an attached suffix, BSD requires a separate argument" {
  run_lab "$PROBE" sed_inplace "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  case $(flavor_of sed) in
    gnu | busybox) [ "$output" = "$(printf 'gnu_form=ok\nbsd_form=fail\nsuffix_form=ok\nsuffix_backup=a\nredirect_mv=ok')" ] ;;
    bsd) [ "$output" = "$(printf 'gnu_form=fail\nbsd_form=ok\nsuffix_form=ok\nsuffix_backup=a\nredirect_mv=ok')" ] ;;
    *) false ;;
  esac
}

@test "sed -i.bak and a redirect plus mv work on every userland, so they are the portable spellings" {
  run_lab "$PROBE" sed_inplace "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  case $(flavor_of sed) in
    gnu | busybox | bsd) ;;
    *) false ;;
  esac
  [[ $output == *$'suffix_form=ok\nsuffix_backup=a\nredirect_mv=ok' ]]
}

@test "sed -E and sed -r are both accepted, so extended regular expressions are not a divergence" {
  run_lab "$PROBE" sed_regex "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  case $(flavor_of sed) in
    gnu | busybox | bsd) [ "$output" = "$(printf 'ere_E=X\nere_r=X')" ] ;;
    *) false ;;
  esac
}

@test "find: -newer, -print0 and -maxdepth are common, -printf is GNU only (and absent from Apple find)" {
  run_lab "$PROBE" find_ops "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  case $(flavor_of find) in
    gnu) [ "$output" = "$(printf 'newer=1\nprint0_names=2\nmaxdepth_files=2\nprintf=one')" ] ;;
    busybox) [ "$output" = "$(printf 'newer=1\nprint0_names=2\nmaxdepth_files=2\nprintf=no')" ] ;;
    bsd)
      # FreeBSD main implements -printf, but Apple's fork keeps it commented out, so branch on the kernel.
      case $(uname -s) in
        Darwin) [ "$output" = "$(printf 'newer=1\nprint0_names=2\nmaxdepth_files=2\nprintf=no')" ] ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "base64: GNU and BusyBox wrap at 76 columns, BSD does not; -D is BSD only" {
  run_lab "$PROBE" base64 "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  case $(flavor_of base64) in
    gnu) [ "$output" = "$(printf 'first_line=76\ndecode_d=ok\ndecode_D=fail\ndecode_long=ok')" ] ;;
    busybox) [ "$output" = "$(printf 'first_line=76\ndecode_d=ok\ndecode_D=fail\ndecode_long=fail')" ] ;;
    bsd) [ "$output" = "$(printf 'first_line=92\ndecode_d=ok\ndecode_D=ok\ndecode_long=ok')" ] ;;
    *) false ;;
  esac
}

@test "awk paragraph mode: every awk but mawk also splits fields on newline" {
  count=0
  awks=$(lab_awks)
  while IFS= read -r cmd; do
    read -r -a words <<<"$cmd"
    run_lab "$PROBE" awk_paragraph "${words[@]}"
    [ "$status" -eq 0 ]
    case $(lab_awk_flavor "${words[@]}") in
      mawk) [ "$output" = nf=2 ] ;;
      gawk | onetrue | busybox) [ "$output" = nf=3 ] ;;
      *) false ;;
    esac
    count=$((count + 1))
  done <<<"$awks"
  [ "$count" -ge 1 ]
}

@test "an unknown probe mode fails with a message" {
  run_lab "$PROBE" no_such_mode "$BATS_TEST_TMPDIR"
  [ "$status" -eq 1 ]
  [[ $output == *"unknown mode: no_such_mode" ]]
}
