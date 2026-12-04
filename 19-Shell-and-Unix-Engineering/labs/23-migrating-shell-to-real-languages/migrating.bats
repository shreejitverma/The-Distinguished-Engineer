#!/usr/bin/env bats
# Lab for "Migrating Shell to Real Languages": what a rewrite must preserve (wait status, signal
# dispositions, errexit exemptions) and how to prove it did (a differential harness, a strangler shim).

setup() {
  load ../lib/lab
  LAB="$BATS_TEST_DIRNAME"
  BIN="$BATS_TEST_TMPDIR/bin"
  FX="$BATS_TEST_TMPDIR/fx"
  mkdir -p "$BIN" "$FX/plain" "$FX/spaced"
  # A missing compiler must fail the test, never skip it.
  "${CC:-cc}" -O2 -Wall -Wextra -Werror -D_FORTIFY_SOURCE=2 -o "$BIN/probe" "$LAB/probe.c"
  "${CC:-cc}" -O2 -Wall -Wextra -Werror -D_FORTIFY_SOURCE=2 -o "$BIN/sizes" "$LAB/sizes.c"
  PROBE="$BIN/probe"
  SIZES="$BIN/sizes"
  LEGACY="$LAB/legacy-sizes.sh"
  PARITY="$LAB/parity.sh"
  SHIM="$LAB/shim.sh"
  SHIM_WAIT="$LAB/shim-wait.sh"
  printf abc >"$FX/plain/alpha"
  : >"$FX/plain/beta"
  : >"$FX/plain/.hidden"
  printf hello >"$FX/spaced/with space"
  export TMPDIR="$BATS_TEST_TMPDIR"
  export TOOL_IMPL=new
  export TOOL_LEGACY="$LEGACY"
  export TOOL_NEW="$SIZES"
}

# probe_run ARG...: run the C probe as a command of the shell under test; stderr is dropped so a
# shell's own "Terminated" notice cannot reach the output.
probe_run() {
  run_lab_c '"$@" 2>/dev/null' sh "$PROBE" "$@"
}

# script_run SCRIPT [ARG...]: the shell under test runs SCRIPT as an argument of the shell under test.
script_run() {
  lab_shell_words
  run_lab_c '"$@" 2>/dev/null' sh "${LAB_SHELL_WORDS[@]}" "$@"
}

# Append a sentinel so Bats retains the exact number of newlines from wc.
wc_run() {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'input=$1; shift; "$@" -c <"$input" && printf .' sh "$FX/plain/alpha" "$@"
}

@test "the probe tells an exit code from a signal death" {
  probe_run status /bin/sh -c 'exit 3'
  [ "$status" -eq 0 ]
  [ "$output" = "exited 3" ]
  probe_run status "$PROBE" raise 15
  [ "$status" -eq 0 ]
  [ "$output" = "signaled 15" ]
}

@test "the shell reports a signal death as a number above 128 that depends on the shell" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '{ "$1" raise 15; echo "$?"; } 2>/dev/null' sh "$PROBE"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | posh | mksh) [ "$output" = 143 ] ;;
    ksh93) [ "$output" = 271 ] ;;
    yash) [ "$output" = 399 ] ;;
    *) false ;;
  esac
}

@test "a wrapper that ends with exit \$? turns a signal death into an exit status" {
  local family version
  lab_shell_words
  TOOL_NEW="$PROBE" run_lab_c '"$@" 2>/dev/null' sh "$PROBE" status "${LAB_SHELL_WORDS[@]}" "$SHIM_WAIT" raise 15
  [ "$status" -eq 0 ]
  family=$(lab_shell_family)
  case $family in
    bash | zsh | zsh-sh | dash | busybox | posh | mksh | yash)
      # 143, or 399 modulo 256 in yash: the caller sees an ordinary exit
      [ "$output" = "exited 143" ]
      ;;
    ksh93)
      version=$(lab_shell_version)
      case $version in
        *93u+m*) [ "$output" = "exited 15" ] ;;  # exit operand masked to 8 bits: 271 -> 15
        *93u+*) [ "$output" = "signaled 15" ] ;; # ksh93u+ 2012 re-raises signal 15 on exit 271
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "a shim that execs the new program keeps the signal death visible to the caller" {
  lab_shell_words
  TOOL_NEW="$PROBE" run_lab_c '"$@" 2>/dev/null' sh "$PROBE" status "${LAB_SHELL_WORDS[@]}" "$SHIM" raise 15
  [ "$status" -eq 0 ]
  [ "$output" = "signaled 15" ]
}

@test "the shim preserves empty and literal arguments" {
  TOOL_NEW="$PROBE" TOOL_IMPL=new script_run "$SHIM" argv '' 'with space' '*' '-n'
  [ "$status" -eq 0 ]
  [ "$output" = "argv[0]=$PROBE
0:
10:with space
1:*
2:-n" ]
}

@test "exec -a changes argv zero only on shells that implement the option" {
  local family
  family=$(lab_shell_family)
  # Convert option rejection to a portable verdict without depending on its diagnostic or code.
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '(exec -a migration-alias "$1" argv "with space") 2>/dev/null || printf "rejected\n"' sh "$PROBE"
  [ "$status" -eq 0 ]
  case $family in
    bash | zsh | zsh-sh | busybox | ksh93 | mksh | yash) [ "$output" = "argv[0]=migration-alias
10:with space" ] ;;
    dash | posh) [ "$output" = rejected ] ;;
    *) false ;;
  esac
}

@test "the shim routes to the legacy or the new implementation by TOOL_IMPL" {
  TOOL_IMPL=new script_run "$SHIM" "$FX/spaced"
  [ "$status" -eq 0 ]
  [ "$output" = "5 with space" ]
  TOOL_IMPL=legacy script_run "$SHIM" "$FX/spaced"
  [ "$status" -eq 0 ]
  [ "$output" = " with
 space" ]
}

@test "the shim defaults to the new implementation" {
  unset TOOL_IMPL
  script_run "$SHIM" "$FX/plain"
  [ "$status" -eq 0 ]
  [ "$output" = "3 alpha
0 beta" ]
}

@test "an unknown TOOL_IMPL is an error, not a silent fallback" {
  TOOL_IMPL=bogus run_lab "$SHIM" "$FX/plain"
  [ "$status" -eq 64 ]
  [ "$output" = "shim: unknown TOOL_IMPL bogus" ]
}

@test "an ignored SIGPIPE is inherited, so the child sees EPIPE instead of dying" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'trap "" PIPE; { "$1" epipe; echo "rc=$?"; } 2>/dev/null' sh "$PROBE"
  [ "$status" -eq 0 ]
  [ "$output" = "sigpipe=ignored
write=EPIPE
rc=0" ]
}

@test "with SIGPIPE at its default the same write kills the child" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '{ "$1" epipe; echo "rc=$?"; } 2>/dev/null' sh "$PROBE"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | posh | mksh) [ "$output" = "sigpipe=default
rc=141" ] ;;
    ksh93) [ "$output" = "sigpipe=default
rc=269" ] ;;
    yash) [ "$output" = "sigpipe=default
rc=397" ] ;;
    *) false ;;
  esac
}

@test "errexit is ignored for a whole function called on the left of ||" {
  run_lab_c 'set -e; f() { false; echo reached; }; f || true; echo done'
  [ "$status" -eq 0 ]
  [ "$output" = "reached
done" ]
}

@test "errexit does stop the same function when it is called plainly" {
  run_lab_c 'set -e; f() { false; echo reached; }; f; echo done'
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "the legacy script splits a name with a space into two bogus entries" {
  script_run "$LEGACY" "$FX/spaced"
  [ "$status" -eq 0 ]
  [ "$output" = " with
 space" ]
}

@test "wc byte-count padding differs across utility implementations" {
  local platform wc_path
  platform=$(uname -s)
  case $platform in
    Darwin)
      wc_run /usr/bin/wc
      [ "$status" -eq 0 ]
      [ "$output" = "       3
." ]
      ;;
    Linux)
      wc_path=$(type -P wc)
      wc_run "$wc_path"
      [ "$status" -eq 0 ]
      [ "$output" = "3
." ]
      ;;
    *) false ;;
  esac
  if command -v gwc >/dev/null 2>&1; then
    wc_run gwc
    [ "$status" -eq 0 ]
    [ "$output" = "3
." ]
  fi
  if command -v busybox >/dev/null 2>&1; then
    wc_run busybox wc
    [ "$status" -eq 0 ]
    [ "$output" = "3
." ]
  fi
}

@test "the replacement keeps a name with a space as one entry and skips hidden files" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '"$1" "$2"' sh "$SIZES" "$FX/spaced"
  [ "$status" -eq 0 ]
  [ "$output" = "5 with space" ]
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '"$1" "$2"' sh "$SIZES" "$FX/plain"
  [ "$status" -eq 0 ]
  [ "$output" = "3 alpha
0 beta" ]
}

@test "parity reports same for agreeing cases and DIFF for the others" {
  run_lab "$PARITY" "$LEGACY" "$SIZES" "$FX/plain" "$FX/spaced" "$FX/missing"
  [ "$status" -eq 1 ]
  [ "$output" = "same plain
DIFF spaced (stdout)
DIFF missing (status 0 -> 1)" ]
}

@test "parity accepts a listed difference and exits 0" {
  printf '%s\n' spaced missing >"$BATS_TEST_TMPDIR/expected"
  run_lab "$PARITY" -e "$BATS_TEST_TMPDIR/expected" "$LEGACY" "$SIZES" "$FX/plain" "$FX/spaced" "$FX/missing"
  [ "$status" -eq 0 ]
  [ "$output" = "same plain
expected-diff spaced (stdout)
expected-diff missing (status 0 -> 1)" ]
}

@test "parity fails on a listed difference that no longer exists" {
  printf '%s\n' plain >"$BATS_TEST_TMPDIR/expected"
  run_lab "$PARITY" -e "$BATS_TEST_TMPDIR/expected" "$LEGACY" "$SIZES" "$FX/plain"
  [ "$status" -eq 1 ]
  [ "$output" = "STALE plain" ]
}

@test "parity compares the new program against itself and finds no difference" {
  run_lab "$PARITY" "$SIZES" "$SIZES" "$FX/plain" "$FX/spaced" "$FX/missing"
  [ "$status" -eq 0 ]
  [ "$output" = "same plain
same spaced
same missing" ]
}

@test "parity with too few arguments is a usage error" {
  run_lab "$PARITY" "$LEGACY" "$SIZES"
  [ "$status" -eq 2 ]
  [ "$output" = "usage: parity.sh [-e EXPECTED] OLD NEW CASE..." ]
}
