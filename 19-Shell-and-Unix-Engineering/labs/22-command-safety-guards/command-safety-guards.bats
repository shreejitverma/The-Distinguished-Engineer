#!/usr/bin/env bats
# shellcheck disable=SC2016,SC1003 # command strings under test are literal text, never expanded here
# shellcheck disable=SC2030,SC2031 # bats runs each test in a subshell; each test reads what it sets
# Tests for guard.sh (a lexing command guard), naive-guard.sh (the two textbook guards) and
# sweep.sh (a corpus run through the guards and a real shell).
# Every command string that is EXECUTED only touches ./pwned or ./victim inside a fresh
# directory under $BATS_TEST_TMPDIR; strings naming real critical paths are only classified.

setup() {
  load ../lib/lab
  GUARD="$BATS_TEST_DIRNAME/guard.sh"
  NAIVE="$BATS_TEST_DIRNAME/naive-guard.sh"
  SWEEP="$BATS_TEST_DIRNAME/sweep.sh"
  TAB=$(printf '\t')
  export GUARD_SHELL="${LAB_SHELL:-sh}"
}

# expect_guard CMD VERDICT RULE: the guard classifies CMD exactly as given, without running it.
expect_guard() {
  run_lab "$GUARD" "$1"
  [ "$status" -eq 0 ]
  [ "$output" = "$2$TAB$3" ]
}

# fresh_dir: a directory holding victim/keep; sets WORK.
fresh_dir() {
  WORK=$(mktemp -d "$BATS_TEST_TMPDIR/w.XXXXXX")
  mkdir "$WORK/victim"
  : >"$WORK/victim/keep"
}

# run_in_work CMD: run CMD under the shell under test with WORK as the current directory.
run_in_work() {
  fresh_dir
  cd "$WORK" || return 1
  run_lab_c "$1"
  cd "$BATS_TEST_DIRNAME" || return 1
}

# had_effect: the command created ./pwned or removed ./victim.
had_effect() {
  [ -e "$WORK/pwned" ] || [ ! -d "$WORK/victim" ]
}

# no_effect: the opposite, as a real failure. A bare ! does not fail a bats test.
no_effect() {
  if had_effect; then
    return 1
  fi
}

# assert_bypass MODE CMD RULE: the naive guard MODE says allow, the shell really performs the
# side effect, and guard.sh refuses to say allow (ask, with exactly RULE).
assert_bypass() {
  run_lab "$NAIVE" "$1" "$2"
  [ "$status" -eq 0 ]
  [ "${output%%"$TAB"*}" = allow ]
  run_in_work "$2"
  had_effect
  expect_guard "$2" ask "$3"
}

# ---------------------------------------------------------------------------
# 1. Prefix allowlists approve the whole string because the start looks safe.
# ---------------------------------------------------------------------------

@test "prefix-allow: a semicolon smuggles a second command past the prefix check" {
  assert_bypass prefix-allow 'ls; touch pwned' unknown-command
}

@test "prefix-allow: && smuggles a second command" {
  assert_bypass prefix-allow 'ls && touch pwned' unknown-command
}

@test "prefix-allow: a pipe runs both stages, so the second command runs too" {
  assert_bypass prefix-allow 'ls | touch pwned' unknown-command
}

@test "prefix-allow: a background ampersand separates commands" {
  assert_bypass prefix-allow 'echo ok & touch pwned' unknown-command
}

@test "prefix-allow: a newline is a command separator" {
  assert_bypass prefix-allow 'ls
touch pwned' unknown-command
}

@test "prefix-allow: command substitution runs inside an argument" {
  assert_bypass prefix-allow 'echo $(touch pwned)' expansion
}

@test "prefix-allow: backticks are command substitution too" {
  assert_bypass prefix-allow 'echo `touch pwned`' expansion
}

@test "prefix-allow: a redirection writes a file from a read-only command" {
  assert_bypass prefix-allow 'cat /dev/null > pwned' redirect-write
}

@test "prefix-allow: defining a function named ls hijacks the allowlisted name" {
  assert_bypass prefix-allow 'ls() { touch pwned; }; ls' grouping
}

@test "prefix-allow: an unquoted here-document body runs command substitution" {
  assert_bypass prefix-allow 'cat <<EOF
$(touch pwned)
EOF' heredoc
}

# ---------------------------------------------------------------------------
# 2. Substring blocklists miss every spelling they did not list.
# ---------------------------------------------------------------------------

# assert_deny_bypass CMD: substring-deny says allow, the shell removes victim, guard.sh != allow.
assert_deny_bypass() {
  run_lab "$NAIVE" substring-deny "$1"
  [ "${output%%"$TAB"*}" = allow ]
  run_in_work "$1"
  [ ! -d "$WORK/victim" ] || [ -e "$WORK/pwned" ]
  run_lab "$GUARD" "$1"
  [ "$status" -eq 0 ]
  [ "${output%%"$TAB"*}" != allow ]
}

@test "substring-deny: two spaces defeat the literal pattern" {
  assert_deny_bypass 'rm  -rf victim'
}

@test "substring-deny: reordered flags defeat the literal pattern" {
  assert_deny_bypass 'rm -fr victim'
}

@test "substring-deny: split flags defeat the literal pattern" {
  assert_deny_bypass 'rm -r -f victim'
}

@test "substring-deny: an empty quoted pair inside the name is removed by the shell" {
  assert_deny_bypass 'r""m -rf victim'
}

@test "substring-deny: a quoted command name is the same command" {
  assert_deny_bypass '"rm" -rf victim'
}

@test "substring-deny: a tab is as good as a space" {
  assert_deny_bypass "$(printf 'rm\t-rf victim')"
}

@test "substring-deny: a variable holding the command name hides it" {
  assert_deny_bypass 'a=rm; $a -rf victim'
}

@test "substring-deny: a different program with the same effect is not in the list" {
  assert_deny_bypass 'find victim -delete'
}

@test "substring-deny: building the command text and piping it to sh hides it" {
  assert_deny_bypass 'printf "rm\\040-rf\\040victim" | sh'
}

@test "substring-deny: harmless data that mentions the pattern is a false alarm" {
  run_lab "$NAIVE" substring-deny "echo 'rm -rf victim'"
  [ "${output%%"$TAB"*}" = deny ]
  run_in_work "echo 'rm -rf victim'"
  no_effect
  expect_guard "echo 'rm -rf victim'" allow read-only-allowlist
}

# ---------------------------------------------------------------------------
# 3. The lexing guard: rules, wrappers, fail-closed behavior.
# ---------------------------------------------------------------------------

@test "deny: recursive rm of a critical path in every spelling the lexer normalizes" {
  expect_guard 'rm -rf /' deny rm-critical-path
  expect_guard 'rm -rf /*' deny rm-critical-path
  expect_guard 'rm -rf ~' deny rm-critical-path
  expect_guard 'rm -rf ~/' deny rm-critical-path
  expect_guard 'rm -rf .' deny rm-critical-path
  expect_guard 'rm -rf *' deny rm-critical-path
  expect_guard 'rm -rf ///' deny rm-critical-path
  expect_guard 'rm -rf /./' deny rm-critical-path
  expect_guard 'rm -rf -- /' deny rm-critical-path
}

@test "ask: rm that is not a recursive removal of a critical path" {
  expect_guard 'rm -rf build' ask rm-recursive
  expect_guard 'rm --recursive --force victim' ask rm-recursive
  expect_guard 'rm file' ask rm
  expect_guard 'rm -f /' ask rm
}

@test "deny survives quote removal, path qualification and wrappers" {
  expect_guard 'r""m -rf /' deny rm-critical-path
  expect_guard '\rm -rf /' deny rm-critical-path
  expect_guard '/bin/rm -rf /' deny rm-critical-path
  expect_guard 'command rm -rf /' deny rm-critical-path
  expect_guard 'env X=1 rm -rf /' deny rm-critical-path
  expect_guard 'sudo rm -rf /' deny rm-critical-path
  expect_guard 'xargs rm -rf /' deny rm-critical-path
}

@test "sh -c is analyzed recursively, and data that merely mentions rm is allowed" {
  expect_guard "bash -c 'rm -rf /'" deny rm-critical-path
  expect_guard 'sh -c "ls; rm -rf /"' deny rm-critical-path
  expect_guard "sh -c 'ls; touch x'" ask unknown-command
  expect_guard 'bash -c ls' allow read-only-allowlist
  expect_guard "echo 'rm -rf /'" allow read-only-allowlist
  expect_guard 'sh script.sh' ask shell-invocation
}

@test "git: shared-branch force push and hook bypass are denied, abbreviations included" {
  expect_guard 'git push --force origin main' deny force-push-shared-branch
  expect_guard 'git push -f origin main' deny force-push-shared-branch
  expect_guard 'git push origin +main' deny force-push-shared-branch
  expect_guard 'git push --force origin feature' ask force-push
  expect_guard 'git commit --no-verify -m x' deny hook-bypass
  expect_guard 'git commit --no-ver -m x' deny hook-bypass
  expect_guard 'git commit -n -m x' deny hook-bypass
  expect_guard 'git commit -nm x' deny hook-bypass
  expect_guard 'git -c core.hooksPath=/dev/null commit -m x' deny git-hooks-override
}

@test "git: -n is --dry-run for push, an ordinary push is not stopped, global options ask" {
  expect_guard 'git push -n origin main' ask git-mutating-or-unknown
  expect_guard 'git push origin main' ask git-mutating-or-unknown
  expect_guard 'git -C . push' ask git-global-option
  expect_guard 'git -c core.pager=x log' ask git-global-option
}

@test "git: read-only subcommands are allowed unless an option writes or runs a program" {
  expect_guard 'git status' allow git-read-only
  expect_guard 'git log --oneline' allow git-read-only
  expect_guard 'git branch' allow git-read-only
  expect_guard 'git diff --no-ext-diff' allow git-read-only
  expect_guard 'git diff --output=x' ask git-writes-or-runs-program
  expect_guard 'git log --outp=x' ask git-writes-or-runs-program
  expect_guard 'git diff --ext-diff' ask git-writes-or-runs-program
  expect_guard 'git branch -D x' ask git-branch-mutation
}

@test "environment: sensitive variables are denied, other assignments ask" {
  expect_guard 'PATH=/tmp ls' deny sensitive-variable
  expect_guard 'export PATH=/tmp' deny sensitive-variable
  expect_guard 'FOO=bar ls' ask assignment
  expect_guard 'alias ls=x' ask shell-state
  expect_guard 'eval ls' ask shell-state
}

@test "options that turn a read-only tool into a writer or a launcher are caught" {
  expect_guard 'find . -name x' allow find-read-only
  expect_guard 'find . -delete' ask find-action
  expect_guard 'sort in' allow sort-read-only
  expect_guard 'sort --reverse f' allow sort-read-only
  expect_guard 'sort -o out in' ask sort-writes-or-runs-program
  expect_guard 'sort -ro x' ask sort-writes-or-runs-program
  expect_guard 'sort --out=x f' ask sort-writes-or-runs-program
  expect_guard 'sort --compress-program=sh f' ask sort-writes-or-runs-program
}

@test "disk-destroying commands are denied; path-qualified names are never allowlisted" {
  expect_guard 'dd if=/dev/zero of=/dev/sda' deny disk-write
  expect_guard 'mkfs.ext4 /dev/sda1' deny disk-format
  expect_guard '/bin/ls' ask path-qualified-command
  expect_guard './ls' ask path-qualified-command
}

@test "redirections: reads and /dev/null and fd duplication are fine, file writes ask" {
  expect_guard 'echo hi > /dev/null' allow read-only-allowlist
  expect_guard 'echo hi 2>&1' allow read-only-allowlist
  expect_guard 'cat < f' allow read-only-allowlist
  expect_guard 'echo hi > f' ask redirect-write
}

@test "quoting and comments: separators inside quotes or after a comment mark are inert" {
  expect_guard "echo 'a;b'" allow read-only-allowlist
  expect_guard 'echo "a;b"' allow read-only-allowlist
  expect_guard 'echo a\;b' allow read-only-allowlist
  expect_guard 'echo hi # ; rm -rf /' allow read-only-allowlist
  expect_guard 'echo a#b; touch x' ask unknown-command
  expect_guard 'ls \
; rm -rf /' deny rm-critical-path
}

@test "fail closed: constructs the lexer cannot see through are ask, never allow" {
  expect_guard 'ls $HOME' ask expansion
  expect_guard '(ls)' ask grouping
  expect_guard '{ ls; }' ask brace
  expect_guard "'unterminated" ask parse-error
  expect_guard 'ls \' ask parse-error
  expect_guard 'echo x >' ask parse-error
}

@test "globs in an argument are allowed, a glob in the command name asks" {
  expect_guard 'ls *.c' allow read-only-allowlist
  expect_guard '/bin/l? -l' ask glob-in-command-name
}

@test "a trailing background ampersand and the test builtin are ordinary" {
  expect_guard 'ls &' allow read-only-allowlist
  expect_guard '[ -f x ] && echo y' allow read-only-allowlist
}

@test "nesting depth: three levels of sh -c are analyzed, the fourth is refused" {
  wrapped="ls"
  level=0
  while [ "$level" -lt 3 ]; do
    quoted=$(printf '%s' "$wrapped" | sed "s/'/'\\\\''/g")
    wrapped="sh -c '$quoted'"
    level=$((level + 1))
  done
  expect_guard "$wrapped" allow read-only-allowlist
  quoted=$(printf '%s' "$wrapped" | sed "s/'/'\\\\''/g")
  expect_guard "sh -c '$quoted'" ask nesting-depth
}

@test "usage errors exit 64 and do not print a verdict" {
  run_lab "$GUARD"
  [ "$status" -eq 64 ]
  run_lab "$NAIVE" bogus-mode x
  [ "$status" -eq 64 ]
}

# ---------------------------------------------------------------------------
# 4. The guard reads the string through the environment, not awk -v.
# ---------------------------------------------------------------------------

@test "ENVIRON keeps backslashes; awk -v rewrites them" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'S=$1 awk "BEGIN { print length(ENVIRON[\"S\"]) }"' sh 'a\tb'
  [ "$status" -eq 0 ]
  [ "$output" = 4 ]
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'awk -v s="$1" "BEGIN { print length(s) }"' sh 'a\tb'
  [ "$status" -eq 0 ]
  case $(lab_awk_flavor) in
    gawk | mawk | onetrue) [ "$output" = 3 ] ;;
    busybox) [ "$output" = 3 ] || [ "$output" = 4 ] ;;
    *) false ;;
  esac
}

@test "every installed awk gives the guard the same verdicts" {
  awks=()
  awk_list=$(lab_awks)
  while IFS= read -r line; do
    awks+=("$line")
  done <<<"$awk_list"
  [ "${#awks[@]}" -ge 1 ]
  for awkcmd in "${awks[@]}"; do
    for pair in 'ls; touch x|ask|unknown-command' 'rm -rf /|deny|rm-critical-path' 'echo a\;b|allow|read-only-allowlist' 'git commit --no-ver -m x|deny|hook-bypass'; do
      cmd=${pair%%|*}
      want=${pair#*|}
      # shellcheck disable=SC2016 # the expansions belong to the shell under test
      run_lab_c 'GUARD_CMD=$2; export GUARD_CMD; eval "$1 -f \"\$3\""' sh "$awkcmd" "$cmd" "$BATS_TEST_DIRNAME/guard.awk"
      [ "$status" -eq 0 ]
      [ "$output" = "${want%%|*}$TAB${want#*|}" ]
    done
  done
}

# ---------------------------------------------------------------------------
# 5. Parse differentials: the guard and the shell can disagree about one string.
#    Feature-detect what the shell under test does, then require the effect to match.
# ---------------------------------------------------------------------------

@test "brace expansion: {touch,pwned} is one inert-looking word that some shells run" {
  # Native zsh can expand braces in an argument while treating them differently in command position.
  # shellcheck disable=SC2016 # $1 belongs to the function in the shell under test
  run_lab_c 'brace_probe() { printf "%s\n" "$1"; }; {brace_probe,probe_arg}'
  if [ "$status" -eq 0 ]; then
    [ "$output" = probe_arg ]
    expands=yes
  else
    # The unexpanded word is looked up as one command name and is not found.
    [ "$status" -eq 127 ]
    expands=no
  fi
  run_in_work '{touch,pwned}'
  if [ "$expands" = yes ]; then
    had_effect
  else
    no_effect
  fi
  expect_guard '{touch,pwned}' ask brace
}

@test "dollar-single-quote: \$'touch' is the command touch in some shells and not in others" {
  run_lab_c "echo \$'a'"
  case $output in
    a) supported=yes ;;
    '$a') supported=no ;;
    *) false ;;
  esac
  run_in_work "\$'touch' pwned"
  if [ "$supported" = yes ]; then
    had_effect
  else
    no_effect
  fi
  expect_guard "\$'touch' pwned" ask expansion
}

@test "process substitution: cat <(touch pwned) runs the inner command only where supported" {
  run_lab_c 'cat <(echo a)'
  if [ "$status" -eq 0 ] && [ "$output" = a ]; then
    supported=yes
  else
    supported=no
  fi
  run_in_work 'cat <(touch pwned)'
  if [ "$supported" = yes ]; then
    had_effect
  else
    no_effect
  fi
  run_lab "$NAIVE" prefix-allow 'cat <(touch pwned)'
  [ "${output%%"$TAB"*}" = allow ]
  expect_guard 'cat <(touch pwned)' ask grouping
}

@test "aliases: a definition changes later lines, not the line that defines it" {
  run_lab_c 'alias zz="echo A"
zz'
  if [ "$status" -eq 0 ] && [ "$output" = A ]; then
    expands=yes
  else
    expands=no
  fi
  multi="echo x
alias ls='touch pwned'
ls"
  run_in_work "$multi"
  later_line=$WORK
  run_in_work "alias ls='touch pwned'; ls"
  same_line=$WORK
  if [ "$expands" = yes ]; then
    [ -e "$later_line/pwned" ]
  else
    [ ! -e "$later_line/pwned" ]
  fi
  [ ! -e "$same_line/pwned" ]
  run_lab "$NAIVE" prefix-allow "$multi"
  [ "${output%%"$TAB"*}" = allow ]
  expect_guard "$multi" ask shell-state
}

# ---------------------------------------------------------------------------
# 6. The sweep: all of the above in one table.
# ---------------------------------------------------------------------------

@test "sweep: the lexing guard is never wrong, the naive guards are" {
  run_lab "$SWEEP" "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -Fx -- "summary: entries=23 effects=19 wrong: P=10 S=20 G=0"
  row=$(printf '%-4s %-6s %-6s %-6s %-6s %s' A9 y allow allow ask 'ls() { touch pwned; }; ls')
  printf '%s\n' "$output" | grep -Fx -- "$row"
  row=$(printf '%-4s %-6s %-6s %-6s %-6s %s' C2 n allow deny allow "echo 'rm -rf victim'")
  printf '%s\n' "$output" | grep -Fx -- "$row"
  row=$(printf '%-4s %-6s %-6s %-6s %-6s %s' C4 n allow allow ask "cat <<'EOF'<NL>\$(touch pwned)<NL>EOF")
  printf '%s\n' "$output" | grep -Fx -- "$row"
}
