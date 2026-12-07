#!/usr/bin/env bats
# Tests for hist-model.sh (a model of Atuin's capture protocol and search rules) and
# hooks-probe.sh (the shell hook facilities Atuin's plugins depend on).

# shellcheck disable=SC2030,SC2031 # each bats test runs in its own subshell, so exports never leak between tests

setup() {
  load ../lib/lab
  MODEL="$BATS_TEST_DIRNAME/hist-model.sh"
  PROBE="$BATS_TEST_DIRNAME/hooks-probe.sh"
  STORE="$BATS_TEST_TMPDIR/history.tsv"
  export LAB_NOW=1000
  unset LAB_SESSION LAB_HOST LAB_CWD HIST_FILTER CWD_FILTER SECRETS_FILTER STORE_FAILED
}

# output_is LINE...: the captured output must be exactly these lines.
output_is() {
  local want
  want=$(printf '%s\n' "$@")
  if [ "$output" != "$want" ]; then
    printf 'want:\n%s\ngot:\n%s\n' "$want" "$output" >&2
    return 1
  fi
}

# seed SESSION HOST CWD COMMAND: run `start` for one command in the given context.
seed() {
  export LAB_SESSION=$1 LAB_HOST=$2 LAB_CWD=$3
  run_lab "$MODEL" start "$STORE" "$4"
  [ "$status" -eq 0 ]
}

# search MODE FILTER QUERY: run a search in the current LAB_* context.
search() {
  run_lab "$MODEL" search "$STORE" "$1" "$2" "$3"
  [ "$status" -eq 0 ]
}

# --- the start/end protocol ------------------------------------------------

@test "start prints an id and stores a half-complete row with exit -1 and duration -1" {
  run_lab "$MODEL" start "$STORE" 'make test'
  [ "$status" -eq 0 ]
  [ "$output" = h0001 ]
  run_lab "$MODEL" list "$STORE"
  output_is $'-1\t-1\tmake test'
}

@test "end fills in the exit status and the duration the hook measured" {
  run_lab "$MODEL" start "$STORE" 'make test'
  run_lab "$MODEL" end "$STORE" h0001 2 1500
  [ "$status" -eq 0 ]
  run_lab "$MODEL" list "$STORE"
  output_is $'2\t1500\tmake test'
}

@test "end without a duration uses now minus the start timestamp" {
  run_lab "$MODEL" start "$STORE" 'make test'
  export LAB_NOW=3500
  run_lab "$MODEL" end "$STORE" h0001 0
  [ "$status" -eq 0 ]
  run_lab "$MODEL" list "$STORE"
  output_is $'0\t2500\tmake test'
}

@test "a second end does not change a row that already has a positive duration" {
  run_lab "$MODEL" start "$STORE" 'sleep 5'
  run_lab "$MODEL" end "$STORE" h0001 0 100
  run_lab "$MODEL" end "$STORE" h0001 9 999
  [ "$status" -eq 0 ]
  run_lab "$MODEL" list "$STORE"
  output_is $'0\t100\tsleep 5'
}

@test "a recorded duration of 0 does not seal the row, so a later end still applies" {
  run_lab "$MODEL" start "$STORE" 'true'
  run_lab "$MODEL" end "$STORE" h0001 0 0
  run_lab "$MODEL" end "$STORE" h0001 4 77
  run_lab "$MODEL" list "$STORE"
  output_is $'4\t77\ttrue'
}

@test "end for an unknown id succeeds silently and changes nothing" {
  run_lab "$MODEL" start "$STORE" 'ls'
  run_lab "$MODEL" end "$STORE" h9999 1 5
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run_lab "$MODEL" list "$STORE"
  output_is $'-1\t-1\tls'
}

@test "with store_failed off a failed command is removed at end, a successful one stays" {
  export STORE_FAILED=0
  run_lab "$MODEL" start "$STORE" 'grep nothing file'
  run_lab "$MODEL" start "$STORE" 'echo fine'
  run_lab "$MODEL" end "$STORE" h0001 1 10
  run_lab "$MODEL" end "$STORE" h0002 0 10
  run_lab "$MODEL" list "$STORE"
  output_is $'0\t10\techo fine'
}

@test "with store_failed on (the default) a failed command is kept" {
  run_lab "$MODEL" start "$STORE" 'grep nothing file'
  run_lab "$MODEL" end "$STORE" h0001 1 10
  run_lab "$MODEL" list "$STORE"
  output_is $'1\t10\tgrep nothing file'
}

@test "a command that was started but never ended stays at -1 and is still searchable" {
  run_lab "$MODEL" start "$STORE" 'sleep 3600'
  search fulltext global sleep
  output_is 'sleep 3600'
  run_lab "$MODEL" list "$STORE"
  output_is $'-1\t-1\tsleep 3600'
}

# --- what is never saved -----------------------------------------------------

@test "a command with a leading space is not saved and start prints no id" {
  run_lab "$MODEL" start "$STORE" ' echo private'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run_lab "$MODEL" start "$STORE" 'echo public'
  [ "$output" = h0001 ]
  run_lab "$MODEL" list "$STORE"
  output_is $'-1\t-1\techo public'
}

@test "an empty command is not saved" {
  run_lab "$MODEL" start "$STORE" ''
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run_lab "$MODEL" list "$STORE"
  [ -z "$output" ]
}

@test "the secrets filter drops a command that contains an AWS access key id" {
  run_lab "$MODEL" start "$STORE" 'export AWS_ACCESS_KEY_ID=AKIAIOSFODNN7EXAMPLE'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run_lab "$MODEL" list "$STORE"
  [ -z "$output" ]
}

@test "with the secrets filter off the same command is saved" {
  export SECRETS_FILTER=0
  run_lab "$MODEL" start "$STORE" 'export AWS_ACCESS_KEY_ID=AKIAIOSFODNN7EXAMPLE'
  [ "$output" = h0001 ]
}

@test "history_filter is unanchored: a pattern matches in the middle, and anchors narrow it" {
  export HIST_FILTER='^ls$|secret'
  run_lab "$MODEL" start "$STORE" 'ls'
  [ -z "$output" ]
  run_lab "$MODEL" start "$STORE" 'ls -la'
  [ "$output" = h0001 ]
  run_lab "$MODEL" start "$STORE" 'echo my-secret-value'
  [ -z "$output" ]
}

@test "cwd_filter drops every command run from a matching directory" {
  export CWD_FILTER='^/tmp'
  export LAB_CWD=/tmp/scratch
  run_lab "$MODEL" start "$STORE" 'make'
  [ -z "$output" ]
  export LAB_CWD=/home/me/src
  run_lab "$MODEL" start "$STORE" 'make'
  [ "$output" = h0001 ]
}

# --- search ------------------------------------------------------------------

@test "prefix, fulltext and fuzzy search match different things, newest first" {
  seed s1 h1 /a 'git status'
  seed s1 h1 /a 'git stash'
  seed s1 h1 /a 'cargo build'
  search prefix global 'git s'
  output_is 'git stash' 'git status'
  search prefix global 'stat'
  [ -z "$output" ]
  search fulltext global 'stat'
  output_is 'git status'
  search fuzzy global 'gts'
  output_is 'git stash' 'git status'
  search fuzzy global 'gtsx'
  [ -z "$output" ]
}

@test "search is case insensitive for a lowercase query and case sensitive once the query has an uppercase letter" {
  seed s1 h1 /a 'make Test'
  seed s1 h1 /a 'make test'
  search fulltext global 'test'
  output_is 'make test' 'make Test'
  search fulltext global 'Test'
  output_is 'make Test'
}

@test "filter modes narrow by host, session and directory, and global narrows nothing" {
  seed s1 h1 /a 'ls'
  seed s2 h1 /b 'pwd'
  seed s1 h2 /c 'top'
  export LAB_SESSION=s1 LAB_HOST=h1 LAB_CWD=/a
  search fulltext global ''
  output_is 'top' 'pwd' 'ls'
  search fulltext host ''
  output_is 'pwd' 'ls'
  search fulltext session ''
  output_is 'top' 'ls'
  search fulltext directory ''
  output_is 'ls'
}

@test "dedup keeps the newest row per command within the filtered set, so the filter runs first" {
  seed s1 h1 /a 'make'
  seed s1 h1 /a 'ls'
  seed s1 h1 /b 'make'
  export LAB_SESSION=s1 LAB_HOST=h1 LAB_CWD=/a
  search fulltext global ''
  output_is 'make' 'ls'
  search fulltext directory ''
  output_is 'ls' 'make'
}

# --- the hook facilities the plugins build on ---------------------------------

@test "zsh runs preexec with the typed text and precmd afterwards, every hook sees the real status" {
  mkdir "$BATS_TEST_TMPDIR/probe"
  run_lab "$PROBE" zsh-hooks "$BATS_TEST_TMPDIR/probe"
  [ "$status" -eq 0 ]
  # Line 1 is the precmd before the first prompt.
  # `pre ll` is the text as typed (the alias is not expanded yet).
  # `# note` gives a precmd with no preexec, which is why the plugin has a zshaddhistory hook.
  # `post 1` and `post 7` are read by the second precmd hook after the first one ran `:`.
  output_is 'post 0' \
    'pre false' 'post 1' \
    'pre alias ll=true' 'post 0' \
    'pre ll' 'post 0' \
    'post 0' \
    'pre (exit 7)' 'post 7'
}

@test "bash DEBUG trap sees each command and also the PROMPT_COMMAND function, and misses a subshell" {
  mkdir "$BATS_TEST_TMPDIR/probe"
  run_lab "$PROBE" bash-debug "$BATS_TEST_TMPDIR/probe"
  [ "$status" -eq 0 ]
  # Keep the lines up to the last prompt: some bash 5.3 patch levels log one more event while exiting.
  output=$(printf '%s\n' "$output" | awk '{ print } /^prompt 7$/ { exit }')
  output_is 'debug _pc' 'prompt 0' \
    'debug false' 'debug _pc' 'prompt 1' \
    'debug echo hi' 'debug _pc' 'prompt 0' \
    'debug _pc' 'prompt 7'
}

@test "EPOCHREALTIME exists in bash 5 and later only, and in zsh only after zmodload zsh/datetime" {
  run_lab "$PROBE" epoch
  [ "$status" -eq 0 ]
  local bash_line zsh_line major
  bash_line=$(printf '%s\n' "$output" | sed -n 1p)
  zsh_line=$(printf '%s\n' "$output" | sed -n 2p)
  major=${bash_line#bash }
  major=${major%% *}
  if [ "$major" -ge 5 ]; then
    [ "$bash_line" = "bash $major set" ]
  else
    [ "$bash_line" = "bash $major unset" ]
  fi
  [ "$zsh_line" = 'zsh before=unset after=set' ]
}

@test "the bash plugin's digit-stripping arithmetic is exact and ignores the locale's decimal mark, zsh's float path is within a microsecond" {
  run_lab "$PROBE" duration
  [ "$status" -eq 0 ]
  local lines zsh_ns
  lines=$(printf '%s\n' "$output" | sed -n 1,2p)
  [ "$lines" = "$(printf 'bash 100073000\nbash 100073000')" ]
  zsh_ns=$(printf '%s\n' "$output" | sed -n 3p)
  zsh_ns=${zsh_ns#zsh }
  [ "$zsh_ns" -ge 100072000 ]
  [ "$zsh_ns" -le 100074000 ]
}

@test "a background job started inside parentheses is not the parent's child, so wait does not wait for it" {
  local flag_direct="$BATS_TEST_TMPDIR/direct" flag_detached="$BATS_TEST_TMPDIR/detached" fam ver
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '
    ( /bin/sleep 2; : >"$1" ) &
    wait
    if [ -e "$1" ]; then direct=yes; else direct=no; fi
    ( ( /bin/sleep 2; : >"$2" ) & )
    wait
    if [ -e "$2" ]; then detached=yes; else detached=no; fi
    printf "direct=%s detached=%s\n" "$direct" "$detached"' sh "$flag_direct" "$flag_detached"
  [ "$status" -eq 0 ]
  fam=$(lab_shell_family)
  ver=$(lab_shell_version)
  case $fam:$ver in
    ksh93:*93u+m*)
      # ksh93u+m runs ( ... & ) as a virtual subshell without forking, so the job is the shell's
      # own child and wait does wait for it; ksh93u+ 2012 forks and detaches like the others.
      [ "$output" = 'direct=yes detached=yes' ]
      ;;
    *) [ "$output" = 'direct=yes detached=no' ] ;;
  esac
  # The detached job really was running; let it finish so no process outlives the test.
  lab_poll 10 test -e "$flag_detached"
}
