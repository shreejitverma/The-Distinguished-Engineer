# shellcheck shell=bash
# shellcheck disable=SC2016,SC2034,SC2154 # code strings for the shell under test hold literal dollar signs; the variables are read by the .bats files; bats run sets status and output
# Shared helpers for the stash tests. Loaded from a .bats file with: load helpers
# The tests run the launcher under the shell under test (LAB_SHELL) through run_lab and run_lab_c.

# stash_setup: a private HOME, an empty store path, and none of the variables that stash reads.
stash_setup() {
  load ../lib/lab
  bats_require_minimum_version 1.5.0
  STASH="$BATS_TEST_DIRNAME/stash"
  CORE="$BATS_TEST_DIRNAME/stash-core.bash"
  STORE="$BATS_TEST_TMPDIR/store"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  unset STASH_STORE STASH_CONFIG STASH_LOCK_TIMEOUT STASH_COLOR NO_COLOR XDG_DATA_HOME XDG_CONFIG_HOME
  ERRF="$BATS_TEST_TMPDIR/stderr"
  export ERRF
  KILL_LIST=''
}

# stash_teardown: stop only the processes this test started, and close the helper descriptor.
stash_teardown() {
  local p
  exec 9>&-
  for p in $KILL_LIST; do
    if kill -0 "$p" 2>/dev/null; then
      kill -KILL "$p" 2>/dev/null || :
    fi
    # Reap only the children this test started; a bare wait also waits for the Bats timer.
    wait "$p" 2>/dev/null || :
  done
}

# bash_family: set IS_BASH to 1 when the shell under test is bash.
# For every other family the launcher must refuse with status 2 before it parses any bash-only syntax,
# so that refusal is asserted here and the caller returns.
bash_family() {
  IS_BASH=0
  case $(lab_shell_family) in
    bash) IS_BASH=1 ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      run_lab "$STASH" --version
      [ "$status" -eq 2 ]
      [ "$output" = 'stash: error: this program requires bash 3.2 or newer' ]
      ;;
    *) false ;;
  esac
}

# st ARGS...: run stash with the test store; stdout and stderr are merged into $output.
st() {
  run_lab "$STASH" -s "$STORE" "$@"
}

# sts ARGS...: run stash with the test store; stdout is $output and stderr is saved in $ERRF.
# $BASH is the path of the bash that runs the -c code, so the launcher runs under that same bash.
sts() {
  run_lab_c '"$BASH" "$0" -s "$1" "${@:2}" 2>"$ERRF"' "$STASH" "$STORE" "$@"
}

# start_stash STDIN_FILE ARGS...: start stash in the background under the shell under test, reading STDIN_FILE.
# Its pid is in BG_PID. The redirection is opened by the background process, so a FIFO does not block the caller.
# Descriptor 3 is closed because bats keeps its result channel there and would wait for a process that holds it.
start_stash() {
  local in=$1
  shift
  lab_shell_words
  "${LAB_SHELL_WORDS[@]}" "$STASH" -s "$STORE" "$@" <"$in" >/dev/null 2>&1 3>&- &
  BG_PID=$!
  KILL_LIST="$KILL_LIST $BG_PID"
}

# staging_has_partial: true once a file in the staging directory holds exactly the text "partial".
staging_has_partial() {
  local f content
  for f in "$STORE"/tmp/*; do
    [ -f "$f" ] || continue
    content=$(cat "$f")
    if [ "$content" = partial ]; then
      return 0
    fi
  done
  return 1
}

# bash_version_number: major*100 + minor of the bash under test, for example 302 or 503.
bash_version_number() {
  local v rest
  v=$(lab_shell_version)
  rest=${v#*.}
  echo $((${v%%.*} * 100 + ${rest%%.*}))
}

file_has_content() {
  [ -s "$1" ]
}

pid_is_gone() {
  ! kill -0 "$1" 2>/dev/null
}
