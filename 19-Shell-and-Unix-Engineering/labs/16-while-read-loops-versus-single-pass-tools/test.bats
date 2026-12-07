#!/usr/bin/env bats
# Tests for while-read loops versus single-pass tools: process counts, pipe consumption,
# the pipeline-stage trap, and the loop's own correctness traps.
# shellcheck disable=SC2016 # expressions belong to the shell under test

setup() {
  load ../lib/lab
  PROBES=$BATS_TEST_DIRNAME/loop_probes.sh
  GEN=$BATS_TEST_DIRNAME/gen_lines.sh
  STUBS=$BATS_TEST_TMPDIR/bin
  mkdir -p "$STUBS"
}

# make_stub NAME: put a NAME in $STUBS that appends one byte to count.NAME, then runs the real NAME.
make_stub() {
  : >"$BATS_TEST_TMPDIR/count.$1"
  printf '#!/bin/sh\nprintf x >>%s\nPATH=%s\nexec %s "$@"\n' \
    "'$BATS_TEST_TMPDIR/count.$1'" "'$PATH'" "$1" >"$STUBS/$1"
  chmod +x "$STUBS/$1"
}

# assert_count NAME N: the stub NAME ran exactly N times.
assert_count() {
  local c
  c=$(wc -c <"$BATS_TEST_TMPDIR/count.$1")
  c=${c##* }
  [ "$c" -eq "$2" ]
}

# xargs_flavor: print gnu, busybox, or bsd for the xargs on PATH.
xargs_flavor() {
  local out
  out=$(xargs --version 2>&1 </dev/null || true)
  case $out in
    *"GNU findutils"* | *"GNU xargs"*) printf 'gnu\n' ;;
    *BusyBox*) printf 'busybox\n' ;;
    *) printf 'bsd\n' ;;
  esac
}

# run_probe MODE FILE: run the probe under the shell under test with the stubs first in PATH.
run_probe() {
  PATH="$STUBS:$PATH" run_lab "$PROBES" "$@"
}

@test "gen_lines prints N deterministic lines" {
  run "$GEN" 3
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  [ "${lines[0]}" = "1:user1:7" ]
  [ "${lines[2]}" = "3:user3:21" ]
}

@test "a per-line pipe into tr runs tr once per line, a single pass runs it once, same output" {
  "$GEN" 50 >"$BATS_TEST_TMPDIR/in"
  make_stub tr
  run_probe upper-loop "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  loop_out=$output
  assert_count tr 50
  make_stub tr
  run_probe upper-pass "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  assert_count tr 1
  [ "$output" = "$loop_out" ]
  [ "${lines[0]}" = "1:USER1:7" ]
}

@test "a loop on read and printf forks per line only where printf is not a builtin; cut runs once, same output" {
  "$GEN" 100 >"$BATS_TEST_TMPDIR/in"
  for t in cut tr awk sed expr printf echo; do make_stub "$t"; done
  run_probe key-loop "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  loop_out=$output
  [ "${#lines[@]}" -eq 100 ]
  for t in cut tr awk sed expr echo; do
    assert_count "$t" 0
  done
  case $(lab_shell_family) in
    # posh 0.14.1 and mksh R59 have no printf builtin (mksh has print), so printf runs once per line.
    posh | mksh) assert_count printf 100 ;;
    bash | zsh | zsh-sh | dash | ksh93 | yash | busybox) assert_count printf 0 ;;
    *) false ;;
  esac
  run_probe key-cut "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  assert_count cut 1
  [ "$output" = "$loop_out" ]
}

@test "the loop and awk agree on a field sum; the loop forks nothing and awk runs once" {
  "$GEN" 200 >"$BATS_TEST_TMPDIR/in"
  expected=0
  i=1
  while [ "$i" -le 200 ]; do
    expected=$((expected + (i * 7) % 100))
    i=$((i + 1))
  done
  make_stub awk
  run_probe sum-loop "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = "$expected" ]
  assert_count awk 0
  run_probe sum-awk "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = "$expected" ]
  assert_count awk 1
}

@test "every installed awk computes the same sum in one pass" {
  "$GEN" 200 >"$BATS_TEST_TMPDIR/in"
  expected=0
  i=1
  while [ "$i" -le 200 ]; do
    expected=$((expected + (i * 7) % 100))
    i=$((i + 1))
  done
  lab_awks >"$BATS_TEST_TMPDIR/awks"
  seen=0
  while IFS= read -r impl; do
    IFS=' ' read -r -a cmd <<<"$impl"
    got=$("${cmd[@]}" -F: '{ s += $3 } END { print s + 0 }' <"$BATS_TEST_TMPDIR/in")
    [ "$got" = "$expected" ]
    seen=$((seen + 1))
  done <"$BATS_TEST_TMPDIR/awks"
  [ "$seen" -ge 1 ]
}

@test "a loop on the right of a pipe loses its counter in shells that fork the last stage" {
  "$GEN" 7 >"$BATS_TEST_TMPDIR/in"
  run_probe count-pipe "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | dash | busybox | mksh | yash | posh | zsh-sh) [ "$output" = 0 ] ;;
    zsh | ksh93) [ "$output" = 7 ] ;;
    *) false ;;
  esac
}

@test "a loop fed by a redirection, or a whole group on the right of a pipe, always counts" {
  "$GEN" 7 >"$BATS_TEST_TMPDIR/in"
  run_probe count-redirect "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = 7 ]
  run_probe count-group "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = 7 ]
}

@test "bash lastpipe keeps the counter, and every other shell has no such option" {
  "$GEN" 7 >"$BATS_TEST_TMPDIR/in"
  run_lab_c 'shopt -s lastpipe || exit 9; n=0; cat "$1" | while IFS= read -r _; do n=$((n + 1)); done; echo "$n"' lab "$BATS_TEST_TMPDIR/in"
  case $(lab_shell_family) in
    bash)
      v=$(lab_shell_version)
      major=${v%%.*}
      minor=${v#*.}
      minor=${minor%%.*}
      if [ "$major" -gt 4 ] || { [ "$major" -eq 4 ] && [ "$minor" -ge 2 ]; }; then
        [ "$status" -eq 0 ]
        [ "$output" = 7 ]
      else
        [ "$status" -eq 9 ]
      fi
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) [ "$status" -eq 9 ] ;;
    *) false ;;
  esac
}

@test "read from a regular file consumes exactly one line from the next process's point of view" {
  "$GEN" 6000 >"$BATS_TEST_TMPDIR/in"
  total=$(wc -c <"$BATS_TEST_TMPDIR/in")
  total=${total##* }
  [ "$total" -gt 65536 ]
  run_probe handoff-file "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = "first=1:user1:7 rest=$((total - 10))" ]
}

@test "read from a pipe takes no byte past the newline" {
  "$GEN" 6000 >"$BATS_TEST_TMPDIR/in"
  total=$(wc -c <"$BATS_TEST_TMPDIR/in")
  total=${total##* }
  run_probe handoff-pipe "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = "first=1:user1:7 rest=$((total - 10))" ]
}

@test "a command in the loop body that reads stdin eats the rest of the loop input" {
  "$GEN" 5 >"$BATS_TEST_TMPDIR/in"
  run_probe steal "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = 1 ]
  run_probe steal-guarded "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = 5 ]
  printf 'x\ny\n' >"$BATS_TEST_TMPDIR/stdin"
  run_probe steal-fd3 "$BATS_TEST_TMPDIR/in" <"$BATS_TEST_TMPDIR/stdin"
  [ "$status" -eq 0 ]
  [ "$output" = 5 ]
}

@test "a final line without a newline is skipped by the plain loop and kept by the || [ -n ] form" {
  printf 'a\nb\nc' >"$BATS_TEST_TMPDIR/in"
  run_probe lastline-plain "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = 2 ]
  run_probe lastline-fixed "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = 3 ]
}

@test "plain read trims whitespace and eats backslashes, IFS= read -r keeps the line" {
  printf '  lead\\tab  trail  \n' >"$BATS_TEST_TMPDIR/in"
  run_probe mangle-plain "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = '[leadtab  trail]' ]
  run_probe mangle-raw "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = '[  lead\tab  trail  ]' ]
}

@test "xargs runs the tool once for all arguments, -n 2 once per pair, the loop once per line" {
  printf '%s\n' a b c d e >"$BATS_TEST_TMPDIR/in"
  printf '#!/bin/sh\nprintf "mytool %%s\\n" "$*"\n' >"$STUBS/mytool"
  chmod +x "$STUBS/mytool"
  run_probe tool-loop "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 5 ]
  [ "${lines[4]}" = "mytool e" ]
  run_probe tool-xargs "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [ "${lines[0]}" = "mytool a b c d e" ]
  run_probe tool-xargs-n2 "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  [ "${lines[0]}" = "mytool a b" ]
  [ "${lines[2]}" = "mytool e" ]
}

@test "xargs with empty input runs the tool once in GNU and BusyBox and not at all in BSD xargs" {
  : >"$BATS_TEST_TMPDIR/empty"
  run_lab_c 'xargs echo X <"$1"' lab "$BATS_TEST_TMPDIR/empty"
  [ "$status" -eq 0 ]
  case $(xargs_flavor) in
    gnu | busybox) [ "$output" = X ] ;;
    bsd) [ -z "$output" ] ;;
    *) false ;;
  esac
  run_lab_c 'xargs -r echo X <"$1"' lab "$BATS_TEST_TMPDIR/empty"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "an unknown probe mode exits 64 with a diagnostic" {
  run_lab "$PROBES" no-such-mode
  [ "$status" -eq 64 ]
  [[ "$output" == *"unknown mode: no-such-mode"* ]]
}
