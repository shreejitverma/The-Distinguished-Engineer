#!/usr/bin/env bats
# Tests for fzf: filter-mode semantics, option sources, and the bash key-binding script it generates.

setup_file() {
  "${CC:-cc}" -Wall -Wextra -Werror -o "${BATS_FILE_TMPDIR}/ctty" "${BATS_TEST_DIRNAME}/ctty.c"
}

setup() {
  load ../lib/lab
  PROBE="${BATS_TEST_DIRNAME}/fzf-probe.sh"
  HARNESS="${BATS_TEST_DIRNAME}/history-harness.sh"
  CTTY="${BATS_FILE_TMPDIR}/ctty"
}

# has_line TEXT: fail unless TEXT is exactly one line of the last `run` output.
has_line() {
  local line
  for line in "${lines[@]}"; do
    if [ "${line}" = "$1" ]; then
      return 0
    fi
  done
  echo "missing line: $1" >&2
  echo "output was: ${output}" >&2
  return 1
}

# fzf_at_least MINOR: succeed when the installed fzf is 0.MINOR or later (`fzf --version` prints "0.60 (devel)" or "0.74.4 (...)").
fzf_at_least() {
  local version minor
  version=$(fzf --version)
  version=${version%% *}
  minor=${version#0.}
  minor=${minor%%.*}
  [ "${version%%.*}" -gt 0 ] || [ "${minor}" -ge "$1" ]
}

# has_bash_flag: succeed when fzf generates its bash integration itself (`fzf --bash`, 0.48.0 and later).
# Before that the same widgets ship as the package's key-bindings.bash, which history-harness.sh reads.
has_bash_flag() {
  fzf --bash >/dev/null 2>&1
}

# fixed_history_script FILE: succeed when the bash integration script FILE carries the oldest-entry fix
# (the perl program strips the trailing newline of every record with s/\n\z//).
fixed_history_script() {
  grep -F -q 's/\n\z//' "$1"
}

@test "the probe runs under the shell under test" {
  run_lab "${PROBE}"
  [ "${status}" -eq 0 ]
}

@test "ranking follows the score, not the input order" {
  run_lab "${PROBE}"
  [ "${status}" -eq 0 ]
  has_line 'rank_ff=fuzzyfinder,fuzzy-blurry-finder'
  has_line 'rank_foob=foobar,foo-bar'
}

@test "exit status is 0 for a match, 1 for no match, 2 for an error" {
  run_lab "${PROBE}"
  has_line 'status=0,1,2'
}

@test "extended-search operators anchor, negate, quote, and alternate" {
  run_lab "${PROBE}"
  has_line 'suffix=main.c,util.c,src/main.c'
  has_line 'prefix=main.c,main.h'
  has_line 'negate=util.c,README'
  has_line 'exact=main.c,main.h,src/main.c'
  has_line 'or=main.c,main.h,util.c'
  has_line 'suffix_strict=a.c'
  has_line 'exact_strict=main'
  has_line 'fuzzy_ain=a-i-n,main'
}

@test "smart case ignores case until the query has an uppercase letter" {
  run_lab "${PROBE}"
  has_line 'smart_lower=README'
  has_line 'smart_upper_status=1'
}

@test "nth limits what is searched and accept-nth limits what is printed" {
  run_lab "${PROBE}"
  has_line 'nth_hit=bob 25'
  has_line 'nth_miss_status=1'
  # --accept-nth arrived in 0.60.0, but filter mode ignored it (printing the whole line) until 0.68.0 (#4636);
  # before 0.60.0 it is an unknown option, a usage error.
  if fzf_at_least 68; then
    has_line 'accept_nth=2'
    has_line 'accept_nth_status=0'
  elif fzf_at_least 60; then
    has_line 'accept_nth=b:2'
    has_line 'accept_nth_status=0'
  else
    has_line 'accept_nth='
    has_line 'accept_nth_status=2'
  fi
}

@test "read0 and print0 keep a newline inside one record" {
  run_lab "${PROBE}"
  has_line 'read0=a/b|c|'
}

@test "FZF_DEFAULT_OPTS is shell-word split, overridden by the command line, and from 0.47 rejected when unterminated" {
  run_lab "${PROBE}"
  has_line 'env_quoted=one'
  has_line 'env_overridden=one'
  if fzf_at_least 47; then
    has_line 'env_unterminated_status=2'
    # shellcheck disable=SC2016 # the dollar sign is part of the expected message
    has_line 'env_unterminated_message=$FZF_DEFAULT_OPTS: invalid command line string'
    has_line 'env_unterminated_cli_status=2'
    # shellcheck disable=SC2016 # the dollar sign is part of the expected message
    has_line 'env_unterminated_cli_output=$FZF_DEFAULT_OPTS: invalid command line string'
  else
    # Before 0.47.0 options.go discarded the shell-words parse error: the broken value is dropped
    # without a message and the command line alone decides.
    has_line 'env_unterminated_cli_status=0'
    has_line 'env_unterminated_cli_output=one'
  fi
}

@test "select-1 and exit-0 finish before any interface exists" {
  # Without --filter, fzf opens /dev/tty inside NewTerminal before deferring UI startup.
  # Give the probe a controlling terminal with no keyboard input so it works in detached containers.
  lab_shell_words
  run "${CTTY}" "${LAB_SHELL_WORDS[@]}" "${PROBE}"
  [ "${status}" -eq 0 ]
  has_line 'select1=abc'
  has_line 'exit0_status=1'
}

@test "the bash integration script defines nothing when a shell sources it non-interactively" {
  local script
  mkdir "${BATS_TEST_TMPDIR}/s"
  run_lab "${HARNESS}" "${BATS_TEST_TMPDIR}/s" script
  [ "${status}" -eq 0 ]
  script=${output}
  [ -s "${script}" ]
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'out=$(. "$1" >/dev/null 2>&1; command -v __fzf_defaults __fzfcmd __fzf_history__); if [ -z "$out" ]; then echo undefined; else echo "defined:$out"; fi' sh "${script}"
  [ "${status}" -eq 0 ]
  [ "${output}" = undefined ]
}

@test "inside interactive bash the integration script defines the widgets it binds" {
  mkdir "${BATS_TEST_TMPDIR}/w"
  run_lab "${HARNESS}" "${BATS_TEST_TMPDIR}/w" widgets
  [ "${status}" -eq 0 ]
  has_line __fzfcmd
  has_line __fzf_select__
  has_line fzf-file-widget
  has_line __fzf_cd__
  has_line __fzf_history__
  if has_bash_flag; then
    # 0.48.0 moved the option defaults every widget shares into __fzf_defaults.
    has_line __fzf_defaults
    run_lab "${HARNESS}" "${BATS_TEST_TMPDIR}" defaults
    [ "${status}" -eq 0 ]
    [ "${lines[0]}" = '--height 30% --min-height 20+ --bind=ctrl-z:ignore --reverse' ]
    [ "${lines[1]}" = '--cycle -m' ]
  else
    # Before it each widget spelled out its own options, so there is no __fzf_defaults.
    [ "${#lines[@]}" -eq 5 ]
  fi
}

@test "the fzf command becomes fzf-tmux only inside tmux with FZF_TMUX set" {
  run_lab "${HARNESS}" "${BATS_TEST_TMPDIR}" cmd
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = 'fzf-tmux -d30% -- ' ]
  [ "${lines[1]}" = fzf ]
  [ "${lines[2]}" = fzf ]
}

@test "the awk history path lists newest first with the oldest entry deduplicated" {
  run_lab "${HARNESS}" "${BATS_TEST_TMPDIR}" history-awk
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = 'selected=printf a' ]
  [ "${lines[1]}" = 'records=4>printf a|3>ls -l|2>echo hi|' ]
}

@test "the history widget feeds fzf a deduplicated list, and releases before the oldest-entry fix leave a stray record" {
  mkdir "${BATS_TEST_TMPDIR}/w"
  if command -v perl >/dev/null 2>&1; then
    run_lab "${HARNESS}" "${BATS_TEST_TMPDIR}/w" history-perl
    [ "${status}" -eq 0 ]
    [ "${lines[0]}" = 'selected=printf a' ]
    if fixed_history_script "${BATS_TEST_TMPDIR}/w/fzf.bash"; then
      [ "${lines[1]}" = 'records=4>printf a|3>ls -l|2>echo hi|' ]
    elif grep -F -q 's/\n/\n\t/gm' "${BATS_TEST_TMPDIR}/w/fzf.bash"; then
      # fzf 0.74.4: the oldest record keeps its newline, so "ls -l" is listed twice, and the program's
      # s/\n/\n\t/gm (a tab after each newline, for multi-line entries) turns its tail into "/>"
      [ "${lines[1]}" = 'records=4>printf a|3>ls -l|2>echo hi|1>ls -l/>|' ]
    else
      # fzf 0.44.1 (Ubuntu 24.04's packaged key-bindings.bash): the same stray record, without that tab
      [ "${lines[1]}" = 'records=4>printf a|3>ls -l|2>echo hi|1>ls -l/|' ]
    fi
  else
    run_lab "${HARNESS}" "${BATS_TEST_TMPDIR}/w" history-awk
    [ "${status}" -eq 0 ]
    [ "${lines[1]}" = 'records=4>printf a|3>ls -l|2>echo hi|' ]
  fi
}

@test "an unknown harness mode is rejected" {
  run_lab "${HARNESS}" "${BATS_TEST_TMPDIR}" no-such-mode
  [ "${status}" -eq 2 ]
}
