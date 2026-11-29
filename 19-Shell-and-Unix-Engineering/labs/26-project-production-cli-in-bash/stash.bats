#!/usr/bin/env bats
# shellcheck disable=SC2016,SC2012,SC2030,SC2031,SC2312 # literal dollar signs in code strings for the shell under test; ls -l is the portable mode probe; ShellCheck reads each @test as a subshell; inside a test the comparison decides pass or fail, not the status of the substitution
# Tests for the stash CLI: the grammar, the exit status contract, atomic writes, configuration precedence,
# the lock, and signal handling. Every functional test runs the launcher under the shell under test.
# A shell that is not bash must refuse with status 2 (bash_family asserts that and the test returns).

setup() {
  load helpers
  stash_setup
}

teardown() {
  stash_teardown
}

# --- the launcher ---------------------------------------------------------------------------------------

@test "the launcher prints the version under bash and refuses with status 2 under every other shell" {
  case $(lab_shell_family) in
    bash)
      run_lab "$STASH" --version
      [ "$status" -eq 0 ]
      [ "$output" = 'stash 1.0.0' ]
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      run_lab "$STASH" --version
      [ "$status" -eq 2 ]
      [ "$output" = 'stash: error: this program requires bash 3.2 or newer' ]
      ;;
    *) false ;;
  esac
}

@test "a relative symlink in another directory finds the core next to the real launcher" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  mkdir -p "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/elsewhere"
  ln -s "$STASH" "$BATS_TEST_TMPDIR/bin/stash-link"
  cd "$BATS_TEST_TMPDIR/elsewhere"
  run_lab ../bin/stash-link --version
  [ "$status" -eq 0 ]
  [ "$output" = 'stash-link 1.0.0' ]
}

@test "a chain of 3 absolute symlinks resolves to the real launcher" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  local i prev=$STASH
  mkdir -p "$BATS_TEST_TMPDIR/chain"
  for i in 1 2 3; do
    ln -s "$prev" "$BATS_TEST_TMPDIR/chain/l$i"
    prev=$BATS_TEST_TMPDIR/chain/l$i
  done
  run_lab "$prev" --version
  [ "$status" -eq 0 ]
  [ "$output" = 'l3 1.0.0' ]
}

# --- usage and the exit status contract -------------------------------------------------------------------

@test "--help goes to stdout with status 0 and nothing on stderr" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  sts --help
  [ "$status" -eq 0 ]
  [[ $output == Usage:* ]]
  [ ! -s "$ERRF" ]
  [ ! -e "$STORE" ]
}

@test "a missing command is a usage error: status 2, empty stdout, diagnostics on stderr" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  sts
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ "$(sed -n 1p "$ERRF")" = 'stash: error: missing command' ]
  [ "$(sed -n 2p "$ERRF")" = "Try 'stash --help' for usage." ]
}

@test "unknown commands, unknown options, and missing operands are all status 2" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  local args
  for args in 'frobnicate' '--frobnicate config' 'set k' 'set' 'get' 'get a b' 'del' 'ls extra' 'run' 'set -x k v' 'config extra' '-s'; do
    # shellcheck disable=SC2086 # the words are split on purpose: each is one argument
    run_lab "$STASH" -s "$STORE" $args
    [ "$status" -eq 2 ] || {
      echo "expected status 2 for: $args (got $status): $output" >&2
      false
    }
  done
  [ ! -e "$STORE" ]
}

@test "an option argument is taken unconditionally: --store -x names a directory, it is not an option" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  cd "$BATS_TEST_TMPDIR"
  run_lab "$STASH" --store -x set k v
  [ "$status" -eq 0 ]
  [ -f "$BATS_TEST_TMPDIR/-x/data/k" ]
}

# --- keys ---------------------------------------------------------------------------------------------------

@test "invalid keys are rejected with status 2 before the store is created" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  local key long
  long=$(awk 'BEGIN { for (i = 0; i < 129; i++) printf "k"; }')
  for key in '' '.hidden' '-x' 'a/b' '../x' 'a b' 'caf\303\251' 'Upper' "$long"; do
    # shellcheck disable=SC2059 # the key is a printf format on purpose: it builds the octal escapes
    key=$(printf -- "$key")
    run_lab "$STASH" -s "$STORE" set "$key" v
    [ "$status" -eq 2 ]
    [ ! -e "$STORE" ]
  done
}

@test "a key of 128 characters is accepted and 129 is not" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  local k128 k129
  k128=$(awk 'BEGIN { for (i = 0; i < 128; i++) printf "k"; }')
  k129=${k128}k
  st set "$k128" v
  [ "$status" -eq 0 ]
  st set "$k129" v
  [ "$status" -eq 2 ]
}

@test "a hostile key never reaches stderr as a control byte or as an extra line" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  local key esc
  esc=$(printf '\033')
  key=$(printf 'a\033[31mred\nforged: error: fake')
  sts get "$key"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ "$(wc -l <"$ERRF" | tr -d ' ')" -eq 2 ]
  if grep -q "$esc" "$ERRF"; then
    false
  fi
  [ "$(sed -n 1p "$ERRF")" = 'stash: error: invalid key: a?[31mred?forged: error: fake' ]
}

# --- values -------------------------------------------------------------------------------------------------

@test "a value from standard input survives byte for byte, including NUL and a missing final newline" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  printf 'a\0b\nc\0\377' >"$BATS_TEST_TMPDIR/payload"
  run_lab_c '"$BASH" "$0" -s "$1" set bin - <"$2"' "$STASH" "$STORE" "$BATS_TEST_TMPDIR/payload"
  [ "$status" -eq 0 ]
  run_lab_c '"$BASH" "$0" -s "$1" get bin >"$2"' "$STASH" "$STORE" "$BATS_TEST_TMPDIR/roundtrip"
  [ "$status" -eq 0 ]
  cmp "$BATS_TEST_TMPDIR/payload" "$BATS_TEST_TMPDIR/roundtrip"
  [ "$(wc -c <"$BATS_TEST_TMPDIR/roundtrip" | tr -d ' ')" -eq 7 ]
}

@test "a value from an argument is stored without a trailing newline and get adds none" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  st set k hello
  [ "$status" -eq 0 ]
  [ "$(wc -c <"$STORE/data/k" | tr -d ' ')" -eq 5 ]
  sts get k
  [ "$status" -eq 0 ]
  [ "$output" = hello ]
  [ ! -s "$ERRF" ]
}

@test "the value - is the only way to name standard input, so an empty value is stored as an empty file" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  st set e ''
  [ "$status" -eq 0 ]
  [ -f "$STORE/data/e" ]
  [ ! -s "$STORE/data/e" ]
}

@test "get of a missing key is status 3 with an empty stdout, and it does not create the store" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  sts get nothing
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  [ "$(cat "$ERRF")" = 'stash: error: no such key: nothing' ]
  [ ! -e "$STORE" ]
}

@test "the store is private: directories 0700 and values 0600 whatever the caller's umask" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  run_lab_c 'umask 000; "$BASH" "$0" -s "$1" set k v' "$STASH" "$STORE"
  [ "$status" -eq 0 ]
  [ "$(ls -ld "$STORE" | cut -c1-10)" = 'drwx------' ]
  [ "$(ls -ld "$STORE/data" | cut -c1-10)" = 'drwx------' ]
  [ "$(ls -l "$STORE/data/k" | cut -c1-10)" = '-rw-------' ]
}

# --- atomic publication -------------------------------------------------------------------------------------

@test "set replaces a value by rename: a new inode, and a reader holding the old file still sees the old value" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  local before after
  st set k 'old value'
  [ "$status" -eq 0 ]
  before=$(ls -i "$STORE/data/k")
  exec 7<"$STORE/data/k"
  st set k 'a much longer replacement value'
  [ "$status" -eq 0 ]
  after=$(ls -i "$STORE/data/k")
  [ "${before%% *}" != "${after%% *}" ]
  [ "$(cat <&7)" = 'old value' ]
  exec 7<&-
  [ "$(cat "$STORE/data/k")" = 'a much longer replacement value' ]
}

@test "after a successful set the staging directory is empty" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  st set k v
  [ "$status" -eq 0 ]
  [ -d "$STORE/tmp" ]
  [ -z "$(ls -A "$STORE/tmp")" ]
}

@test "a failed publish exits 1, names the key, and leaves no staging file" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  st set seed v
  chmod 500 "$STORE/data"
  st set k v
  chmod 700 "$STORE/data"
  [ "$status" -eq 1 ]
  [[ $output == *'cannot store k'* ]]
  [ -z "$(ls -A "$STORE/tmp")" ]
  [ ! -e "$STORE/data/k" ]
}

@test "a directory where a value should be is refused and nothing is moved into it" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  mkdir -p "$STORE/data/k"
  st set k v
  [ "$status" -eq 1 ]
  [[ $output == *'store is damaged: k is a directory'* ]]
  [ -z "$(ls -A "$STORE/data/k")" ]
  st set -n k v
  [ "$status" -eq 1 ]
  [ -z "$(ls -A "$STORE/data/k")" ]
}

@test "set -n creates once: the second attempt is status 6 and the value is unchanged" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  st set -n k first
  [ "$status" -eq 0 ]
  st set -n k second
  [ "$status" -eq 6 ]
  [[ $output == *'key exists: k'* ]]
  [ "$(cat "$STORE/data/k")" = first ]
  st set k third
  [ "$status" -eq 0 ]
  [ "$(cat "$STORE/data/k")" = third ]
  [ -z "$(ls -A "$STORE/tmp")" ]
}

@test "of 8 racing set -n calls exactly one wins and the stored value is the winner's" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  local i winner='' wins=0 rc pid
  local -a pids
  lab_shell_words
  mkdir -p "$STORE/data" "$STORE/tmp"
  for i in 1 2 3 4 5 6 7 8; do
    "${LAB_SHELL_WORDS[@]}" "$STASH" -s "$STORE" set -n k "v$i" </dev/null >/dev/null 2>&1 3>&- &
    pids[i]=$!
    KILL_LIST="$KILL_LIST $!"
  done
  for i in 1 2 3 4 5 6 7 8; do
    rc=0
    pid=${pids[i]}
    wait "$pid" || rc=$?
    case $rc in
      0)
        wins=$((wins + 1))
        winner=v$i
        ;;
      6) ;;
      *) false ;;
    esac
  done
  [ "$wins" -eq 1 ]
  [ "$(cat "$STORE/data/k")" = "$winner" ]
  [ -z "$(ls -A "$STORE/tmp")" ]
}

# --- del and ls -------------------------------------------------------------------------------------------------

@test "del is idempotent, and del -e reports a missing key with status 3" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  st set k v
  st del k
  [ "$status" -eq 0 ]
  [ ! -e "$STORE/data/k" ]
  st del k
  [ "$status" -eq 0 ]
  st del -e k
  [ "$status" -eq 3 ]
  st del -e
  [ "$status" -eq 2 ]
  st del '../k'
  [ "$status" -eq 2 ]
}

@test "ls sorts bytewise (digit, underscore, lowercase), ignores stray directories, and -0 separates with NUL" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  local k
  for k in b a.b a 9 _x; do
    st set "$k" v
    [ "$status" -eq 0 ]
  done
  mkdir "$STORE/data/dir"
  run_lab_c 'LC_ALL=en_US.UTF-8 "$BASH" "$0" -s "$1" ls 2>/dev/null' "$STASH" "$STORE"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '9\n_x\na\na.b\nb')" ]
  run_lab_c '"$BASH" "$0" -s "$1" ls -0 >"$2"' "$STASH" "$STORE" "$BATS_TEST_TMPDIR/nul"
  [ "$status" -eq 0 ]
  printf '9\0_x\0a\0a.b\0b\0' >"$BATS_TEST_TMPDIR/nul.expected"
  cmp "$BATS_TEST_TMPDIR/nul" "$BATS_TEST_TMPDIR/nul.expected"
}

@test "ls --format=json prints a JSON array, and [] for an empty store" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  st ls --format=json
  [ "$status" -eq 0 ]
  [ "$output" = '[]' ]
  st set b v
  st set a v
  st ls --format=json
  [ "$output" = '["a","b"]' ]
  st ls -0 --format=json
  [ "$status" -eq 2 ]
  st ls --format=yaml
  [ "$status" -eq 2 ]
  st ls
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'a\nb')" ]
}

# --- configuration precedence ------------------------------------------------------------------------------------

@test "a setting comes from the default, then the config file, then the environment, then the option" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  printf '%s\n' "store=$BATS_TEST_TMPDIR/from-config" 'lock_timeout = 7' >"$BATS_TEST_TMPDIR/config"
  export XDG_DATA_HOME="$BATS_TEST_TMPDIR/xdg"
  run_lab "$STASH" config
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed -n 1p)" = "$(printf 'store\t%s\tdefault' "$BATS_TEST_TMPDIR/xdg/stash")" ]
  export STASH_CONFIG="$BATS_TEST_TMPDIR/config"
  run_lab "$STASH" config
  [ "$(printf '%s\n' "$output" | sed -n 1p)" = "$(printf 'store\t%s\tconfig' "$BATS_TEST_TMPDIR/from-config")" ]
  [ "$(printf '%s\n' "$output" | sed -n 2p)" = "$(printf 'lock_timeout\t7\tconfig')" ]
  [ "$(printf '%s\n' "$output" | sed -n 4p)" = "$(printf 'config_file\t%s\tenv' "$BATS_TEST_TMPDIR/config")" ]
  export STASH_STORE="$BATS_TEST_TMPDIR/from-env"
  run_lab "$STASH" config
  [ "$(printf '%s\n' "$output" | sed -n 1p)" = "$(printf 'store\t%s\tenv' "$BATS_TEST_TMPDIR/from-env")" ]
  run_lab "$STASH" --store "$BATS_TEST_TMPDIR/from-flag" -t 3 config
  [ "$(printf '%s\n' "$output" | sed -n 1p)" = "$(printf 'store\t%s\tflag' "$BATS_TEST_TMPDIR/from-flag")" ]
  [ "$(printf '%s\n' "$output" | sed -n 2p)" = "$(printf 'lock_timeout\t3\tflag')" ]
}

@test "a relative XDG_DATA_HOME is ignored, and with no HOME and no other source there is no store" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  export XDG_DATA_HOME=relative/dir
  run_lab "$STASH" config
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed -n 1p)" = "$(printf 'store\t%s\tdefault' "$HOME/.local/share/stash")" ]
  run_lab_c 'unset HOME XDG_DATA_HOME; exec "$BASH" "$0" config' "$STASH"
  [ "$status" -eq 2 ]
  [[ $output == *'no store: pass --store, set STASH_STORE, or set HOME'* ]]
}

@test "the config file is data: comments, blanks, spaces, CRLF, and a last line without a newline parse; nothing expands" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  printf '# a comment\r\n\r\n  store =  /x/$HOME/$(touch %s/pwned)/y  \r\nlock_timeout=5' "$BATS_TEST_TMPDIR" >"$BATS_TEST_TMPDIR/config"
  export STASH_CONFIG="$BATS_TEST_TMPDIR/config"
  run_lab "$STASH" config
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2016 # the dollar signs in the expected value are literal on purpose
  [ "$(printf '%s\n' "$output" | sed -n 1p)" = "$(printf 'store\t/x/$HOME/$(touch %s/pwned)/y\tconfig' "$BATS_TEST_TMPDIR")" ]
  [ "$(printf '%s\n' "$output" | sed -n 2p)" = "$(printf 'lock_timeout\t5\tconfig')" ]
  [ ! -e "$BATS_TEST_TMPDIR/pwned" ]
}

@test "a bad config is status 5 with the line number, and an unreadable STASH_CONFIG is status 5" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  export STASH_CONFIG="$BATS_TEST_TMPDIR/config"
  printf 'store=/ok\nbogus=1\n' >"$STASH_CONFIG"
  run_lab "$STASH" config
  [ "$status" -eq 5 ]
  [[ $output == *"config:2: unknown key: bogus"* ]]
  printf 'store=/ok\nnot a setting\n' >"$STASH_CONFIG"
  run_lab "$STASH" config
  [ "$status" -eq 5 ]
  [[ $output == *'config:2: expected key=value'* ]]
  printf 'lock_timeout=soon\n' >"$STASH_CONFIG"
  run_lab "$STASH" config
  [ "$status" -eq 5 ]
  [[ $output == *'invalid lock_timeout from config: soon must be a whole number of seconds'* ]]
  printf 'store=relative\n' >"$STASH_CONFIG"
  run_lab "$STASH" config
  [ "$status" -eq 5 ]
  export STASH_CONFIG="$BATS_TEST_TMPDIR/missing"
  run_lab "$STASH" config
  [ "$status" -eq 5 ]
  [[ $output == *'STASH_CONFIG is not a readable file'* ]]
}

@test "the same invalid value is status 2 from an option or the environment and status 5 from the file" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  run_lab "$STASH" -s "$STORE" -t -1 config
  [ "$status" -eq 2 ]
  run_lab "$STASH" -s "$STORE" -t 99999 config
  [ "$status" -eq 2 ]
  [[ $output == *'must be at most 9999 seconds'* ]]
  STASH_LOCK_TIMEOUT=abc run_lab "$STASH" -s "$STORE" config
  [ "$status" -eq 2 ]
  [[ $output == *'invalid lock_timeout from env: abc'* ]]
  run_lab "$STASH" -s "$STORE" --color=rainbow config
  [ "$status" -eq 2 ]
  [[ $output == *'invalid color from flag: rainbow must be auto, always, or never'* ]]
}

# --- diagnostics ----------------------------------------------------------------------------------------------------

@test "info appears only with -v, on stderr, and -q keeps errors but hides warnings" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  sts set k v
  [ ! -s "$ERRF" ]
  sts -v set k w
  [ -z "$output" ]
  [ "$(cat "$ERRF")" = 'stash: info: stored k' ]
  sts -q get missing
  [ "$status" -eq 3 ]
  [ "$(cat "$ERRF")" = 'stash: error: no such key: missing' ]
  sts -vv config
  grep -q '^stash: debug: store=' "$ERRF"
  sts -vvv config
  [ "$status" -eq 0 ]
}

@test "color is off without a terminal, --color=always adds escapes to stderr only, and an option beats the environment" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  local esc
  esc=$(printf '\033')
  sts get missing
  if grep -q "$esc" "$ERRF"; then
    false
  fi
  sts --color=always get missing
  grep -q "${esc}\[31merror${esc}\[0m" "$ERRF"
  [ -z "$output" ]
  STASH_COLOR=always sts get missing
  grep -q "${esc}\[31merror" "$ERRF"
  STASH_COLOR=always sts --color=never get missing
  if grep -q "$esc" "$ERRF"; then
    false
  fi
}

@test "writing to a closed standard output fails with status 1 instead of reporting success" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  st set k v
  run_lab_c '"$BASH" "$0" -s "$1" get k >&- 2>/dev/null' "$STASH" "$STORE"
  [ "$status" -eq 1 ]
}

# --- run, the lock, and signals ----------------------------------------------------------------------------------------

@test "run holds the lock while the command runs, releases it after, and returns the command's status" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  run_lab_c '"$BASH" "$0" -s "$1" run -- sh -c "[ -d \"\$1/lock\" ] && cat \"\$1/lock/pid\"; exit 7" sh "$1"' "$STASH" "$STORE"
  [ "$status" -eq 7 ]
  [[ $output =~ ^[0-9]+$ ]]
  [ ! -e "$STORE/lock" ]
}

@test "run reports an unknown command as 127, and a command named like an internal function is not that function" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  st run -- nosuchcommand-xyz
  [ "$status" -eq 127 ]
  st run -- printable hello
  [ "$status" -eq 127 ]
  [[ $output != *hello* ]]
  [ ! -e "$STORE/lock" ]
}

@test "run passes its standard input to the command" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  run_lab_c 'printf "from the pipe" | "$BASH" "$0" -s "$1" run -- /bin/cat' "$STASH" "$STORE"
  [ "$status" -eq 0 ]
  [ "$output" = 'from the pipe' ]
}

@test "a second run times out with status 4 after the timeout, naming the holder, while the first keeps the lock" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  local t0 elapsed holder
  start_stash /dev/null run -- sh -c 'echo $$ >"$1"; exec /bin/sleep 30' sh "$BATS_TEST_TMPDIR/child.pid"
  holder=$BG_PID
  lab_poll 10 file_has_content "$BATS_TEST_TMPDIR/child.pid"
  KILL_LIST="$KILL_LIST $(cat "$BATS_TEST_TMPDIR/child.pid")"
  t0=$SECONDS
  st -t 1 run -- true
  elapsed=$((SECONDS - t0))
  [ "$status" -eq 4 ]
  [ "$elapsed" -ge 1 ]
  [[ $output == *"lock held by pid $holder after 1s"* ]]
  st -t 0 run -- true
  [ "$status" -eq 4 ]
  [[ $output == *'after 0s'* ]]
  [ -d "$STORE/lock" ]
}

@test "TERM, INT, and HUP to run reach the command, release the lock, and end stash by that signal" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  local sig want rc child
  for sig in TERM INT HUP; do
    case $sig in
      TERM) want=143 ;;
      INT) want=130 ;;
      HUP) want=129 ;;
      *) false ;;
    esac
    : >"$BATS_TEST_TMPDIR/child.pid"
    set -m
    start_stash /dev/null run -- sh -c 'echo $$ >"$1"; exec /bin/sleep 30' sh "$BATS_TEST_TMPDIR/child.pid"
    set +m
    lab_poll 10 file_has_content "$BATS_TEST_TMPDIR/child.pid"
    child=$(cat "$BATS_TEST_TMPDIR/child.pid")
    KILL_LIST="$KILL_LIST $child"
    kill -s "$sig" "$BG_PID"
    rc=0
    wait "$BG_PID" || rc=$?
    [ "$rc" -eq "$want" ] || {
      echo "signal $sig: expected $want, got $rc" >&2
      false
    }
    lab_poll 10 pid_is_gone "$child"
    [ ! -e "$STORE/lock" ]
  done
}

@test "a lock whose owner is dead is stolen with a warning, and -q hides the warning" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  local dead
  /bin/sleep 0 3>&- &
  dead=$!
  wait "$dead"
  mkdir -p "$STORE/lock"
  echo "$dead" >"$STORE/lock/pid"
  sts run -- echo ran
  [ "$status" -eq 0 ]
  [ "$output" = ran ]
  [ "$(cat "$ERRF")" = "stash: warn: removed stale lock of dead pid $dead" ]
  [ ! -e "$STORE/lock" ]
  mkdir -p "$STORE/lock"
  echo "$dead" >"$STORE/lock/pid"
  sts -q run -- echo ran
  [ "$status" -eq 0 ]
  [ ! -s "$ERRF" ]
}

@test "a lock whose owner is alive, or unknown, is never stolen" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  local alive
  /bin/sleep 30 3>&- &
  alive=$!
  KILL_LIST="$KILL_LIST $alive"
  mkdir -p "$STORE/lock"
  echo "$alive" >"$STORE/lock/pid"
  st -t 0 run -- echo ran
  [ "$status" -eq 4 ]
  [[ $output == *"lock held by pid $alive"* ]]
  [ "$(cat "$STORE/lock/pid")" = "$alive" ]
  : >"$STORE/lock/pid"
  st -t 0 run -- echo ran
  [ "$status" -eq 4 ]
  [[ $output == *'pid unknown'* ]]
}

@test "TERM while set is blocked reading standard input removes the staging file and publishes nothing" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  local rc=0
  mkfifo "$BATS_TEST_TMPDIR/in"
  start_stash "$BATS_TEST_TMPDIR/in" set k -
  exec 9>"$BATS_TEST_TMPDIR/in"
  printf partial >&9
  lab_poll 10 staging_has_partial
  kill -s TERM "$BG_PID"
  wait "$BG_PID" || rc=$?
  [ "$rc" -eq 143 ]
  [ -z "$(ls -A "$STORE/tmp")" ]
  [ ! -e "$STORE/data/k" ]
}
