#!/usr/bin/env bats
# shellcheck disable=SC2312 # each test compares captured output, so a failing command already fails its comparison
# Script design drills: one reference script (snapshot.sh) that publishes a release with a lock,
# a staging directory, an atomic link flip, a dry run, and a defined exit-status contract,
# and the failure paths (bad usage, held lock, failed copy, signals, SIGKILL) that prove each choice.

setup() {
  load ../lib/lab
  SNAP="$BATS_TEST_DIRNAME/snapshot.sh"
  SRC="$BATS_TEST_TMPDIR/src dir"
  DEST="$BATS_TEST_TMPDIR/dest"
  mkdir -p "$SRC" "$DEST"
  printf 'v1\n' >"$SRC/app.txt"
  printf 'hidden\n' >"$SRC/.hidden"
  printf 'dash\n' >"$SRC/-n"
  printf 'space\n' >"$SRC/with space"
}

# run_split ARG...: run snapshot.sh under the shell under test; stdout is $output, stderr is $errtext.
run_split() {
  rm -f "$BATS_TEST_TMPDIR/err"
  run_lab_c "exec ${LAB_SHELL:-sh} \"\$@\" 2>\"$BATS_TEST_TMPDIR/err\"" snapshot "$SNAP" "$@"
  errtext=$(cat "$BATS_TEST_TMPDIR/err")
}

# tree_state DIR: every path under DIR, sorted, with its type, link target or checksum.
tree_state() {
  local p sum
  (
    cd "$1" || exit 1
    find . | LC_ALL=C sort | while IFS= read -r p; do
      if [ -L "$p" ]; then
        printf '%s -> %s\n' "$p" "$(readlink "$p")"
      elif [ -d "$p" ]; then
        printf '%s/\n' "$p"
      else
        sum=$(cksum <"$p")
        printf '%s %s\n' "$p" "$sum"
      fi
    done
  )
}

# expect_usage_error ARG...: snapshot.sh rejects the arguments with status 64, usage text on stderr, nothing on stdout.
expect_usage_error() {
  run_split "$@"
  [ "$status" -eq 64 ]
  [ "$output" = "" ]
  case $errtext in
    snapshot:*"Usage: snapshot.sh"*) ;;
    *) false ;;
  esac
}

# publish ID [OPTION...]: a successful run of snapshot.sh for release ID.
publish() {
  local id=$1
  shift
  run_split -i "$id" "$@" "$SRC" "$DEST"
  [ "$status" -eq 0 ]
}

@test "a first publish copies every file, hidden and dash-named ones included, and links current" {
  run_split -i r1 "$SRC" "$DEST"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'copied releases/r1\ncurrent -> releases/r1')" ]
  [ "$errtext" = "" ]
  [ "$(readlink "$DEST/current")" = releases/r1 ]
  [ "$(cat "$DEST/current/app.txt")" = v1 ]
  [ "$(cat "$DEST/current/.hidden")" = hidden ]
  [ "$(cat "$DEST/current/-n")" = dash ]
  [ "$(cat "$DEST/current/with space")" = space ]
  [ ! -e "$DEST/.lock" ]
  [ "$(find "$DEST" -maxdepth 1 -name '.stage.*' | wc -l | tr -d ' ')" = 0 ]
}

@test "the published release directory is not left at the 0700 mode mktemp gave its staging directory" {
  publish r1
  mode=$(ls -ld "$DEST/releases/r1")
  perms=${mode%% *}
  # ls appends @ (extended attributes), + (ACL) or . (SELinux) to the mode string on some systems
  perms=${perms%[@+.]}
  [ "$perms" = drwxr-xr-x ]
}

@test "publishing the same release again is a no-op that exits 0 and changes nothing" {
  publish r1
  before=$(tree_state "$DEST")
  run_split -i r1 "$SRC" "$DEST"
  [ "$status" -eq 0 ]
  [ "$output" = "ok releases/r1 is current" ]
  [ "$(tree_state "$DEST")" = "$before" ]
}

@test "a second release moves current and leaves the first release intact" {
  publish r1
  printf 'v2\n' >"$SRC/app.txt"
  run_split -i r2 "$SRC" "$DEST"
  [ "$status" -eq 0 ]
  [ "$(readlink "$DEST/current")" = releases/r2 ]
  [ "$(cat "$DEST/current/app.txt")" = v2 ]
  [ "$(cat "$DEST/releases/r1/app.txt")" = v1 ]
}

@test "prune keeps the newest KEEP releases and reports each removal" {
  publish r1 -k 2
  publish r2 -k 2
  run_split -i r3 -k 2 "$SRC" "$DEST"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'copied releases/r3\ncurrent -> releases/r3\npruned releases/r1')" ]
  [ ! -e "$DEST/releases/r1" ]
  [ -d "$DEST/releases/r2" ]
  [ -d "$DEST/releases/r3" ]
}

@test "prune never removes the release just published, even when its name sorts first" {
  publish r1 -k 3
  publish r2 -k 3
  publish r3 -k 3
  run_split -i r0 -k 1 "$SRC" "$DEST"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'copied releases/r0\ncurrent -> releases/r0\npruned releases/r1\npruned releases/r2\npruned releases/r3')" ]
  [ "$(cat "$DEST/current/app.txt")" = v1 ]
  [ -d "$DEST/releases/r0" ]
}

@test "a dry run prints the plan and leaves the destination byte for byte unchanged" {
  publish r1
  publish r2
  before=$(tree_state "$DEST")
  run_split -n -i r3 -k 2 "$SRC" "$DEST"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'would copy releases/r3\nwould link current -> releases/r3\nwould prune releases/r1')" ]
  [ "$(tree_state "$DEST")" = "$before" ]
  [ ! -e "$DEST/.lock" ]
  run_split -i r3 -k 2 "$SRC" "$DEST"
  [ "$status" -eq 0 ]
  [ ! -e "$DEST/releases/r1" ]
  [ -d "$DEST/releases/r3" ]
}

@test "a dry run of a release that is already current says so and changes nothing" {
  publish r1
  before=$(tree_state "$DEST")
  run_split -n -i r1 "$SRC" "$DEST"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'have releases/r1\nok releases/r1 is current')" ]
  [ "$(tree_state "$DEST")" = "$before" ]
}

@test "usage errors exit 64 with the diagnostic and the usage text on stderr and nothing on stdout" {
  expect_usage_error
  expect_usage_error "$SRC"
  expect_usage_error -x "$SRC" "$DEST"
  expect_usage_error -k "$SRC" "$DEST"
  expect_usage_error -i
  expect_usage_error -k 0 "$SRC" "$DEST"
  expect_usage_error -k abc "$SRC" "$DEST"
  expect_usage_error -k -1 "$SRC" "$DEST"
  expect_usage_error -i ../x "$SRC" "$DEST"
  expect_usage_error -i .hidden "$SRC" "$DEST"
  expect_usage_error "$SRC" "$DEST" extra
  run_split -x "$SRC" "$DEST"
  [ "${errtext%%$'\n'*}" = "snapshot: unknown option -x" ]
  run_split -k
  [ "${errtext%%$'\n'*}" = "snapshot: option -k needs an argument" ]
  run_split -k 0 "$SRC" "$DEST"
  [ "${errtext%%$'\n'*}" = "snapshot: KEEP must be at least 1: 0" ]
  [ ! -e "$DEST/releases" ]
}

@test "-h prints the usage to stdout and exits 0" {
  run_split -h
  [ "$status" -eq 0 ]
  [ "${output%%$'\n'*}" = "Usage: snapshot.sh [-n] [-k KEEP] [-i ID] SRC DEST" ]
  [ "$errtext" = "" ]
}

@test "a missing source or destination exits 66 and creates nothing" {
  run_split -i r1 "$SRC/nope" "$DEST"
  [ "$status" -eq 66 ]
  [ "$errtext" = "snapshot: source is not a directory: $SRC/nope" ]
  before=$(tree_state "$DEST")
  run_split -i r1 "$SRC" "$BATS_TEST_TMPDIR/nodest"
  [ "$status" -eq 66 ]
  [ ! -e "$BATS_TEST_TMPDIR/nodest" ]
  [ "$(tree_state "$DEST")" = "$before" ]
}

@test "an operand that starts with a hyphen is a directory name once options end with --" {
  mkdir "$BATS_TEST_TMPDIR/cwd"
  mkdir "$BATS_TEST_TMPDIR/cwd/-src"
  printf 'x\n' >"$BATS_TEST_TMPDIR/cwd/-src/f"
  cd "$BATS_TEST_TMPDIR/cwd"
  run_split -i r1 -- -src "$DEST"
  [ "$status" -eq 0 ]
  [ "$(cat "$DEST/current/f")" = x ]
}

@test "a lock held by another run exits 75, names the holder, and is left untouched" {
  mkdir "$DEST/.lock"
  printf '4242\n' >"$DEST/.lock/pid"
  run_split -i r1 "$SRC" "$DEST"
  [ "$status" -eq 75 ]
  [ "$output" = "" ]
  case $errtext in
    "snapshot: locked by pid 4242: "*) ;;
    *) false ;;
  esac
  [ "$(cat "$DEST/.lock/pid")" = 4242 ]
  [ ! -e "$DEST/releases" ]
  [ ! -L "$DEST/current" ]
}

@test "a lock path that cannot be created is a different failure from a held lock" {
  printf 'not a directory\n' >"$DEST/.lock"
  run_split -i r1 "$SRC" "$DEST"
  [ "$status" -eq 73 ]
  case $errtext in
    "snapshot: cannot create lock "*) ;;
    *) false ;;
  esac
  [ -f "$DEST/.lock" ]
}

@test "a failed copy exits 74 and leaves no staging directory, no lock, and the old current" {
  publish r1
  mkdir "$BATS_TEST_TMPDIR/shim"
  printf '#!/bin/sh\nexit 1\n' >"$BATS_TEST_TMPDIR/shim/cp"
  chmod +x "$BATS_TEST_TMPDIR/shim/cp"
  before=$(tree_state "$DEST")
  PATH="$BATS_TEST_TMPDIR/shim:$PATH" run_split -i r2 "$SRC" "$DEST"
  [ "$status" -eq 74 ]
  [ "$errtext" = "snapshot: copy failed: $SRC" ]
  [ "$(tree_state "$DEST")" = "$before" ]
}

@test "SIGTERM and SIGHUP at the worst moment clean up and kill the script with that signal" {
  local sig want
  publish r1
  before=$(tree_state "$DEST")
  for sig in TERM HUP; do
    case $sig in
      TERM) want=143 ;;
      HUP)
        case $(lab_shell_family) in
          # In zsh, `trap - HUP` restores zsh's zhandler rather than SIG_DFL; as the trap returns
          # into point(), SIGHUP is unblocked and zhandler calls zexit(SIGHUP, ZEXIT_SIGNAL) -> 1.
          zsh | zsh-sh) want=1 ;;
          bash | dash | ksh93 | mksh | yash | posh | busybox) want=129 ;;
          *) false ;;
        esac
        ;;
      *) false ;;
    esac
    SNAPSHOT_AT=copied SNAPSHOT_SIG=$sig run_split -i r2 "$SRC" "$DEST"
    [ "$status" -eq "$want" ]
    [ "$output" = "" ]
    [ "$(tree_state "$DEST")" = "$before" ]
  done
}

@test "SIGKILL leaves the lock and the staging directory, current is untouched, and the next run refuses until an operator clears the lock" {
  publish r1
  SNAPSHOT_AT=copied SNAPSHOT_SIG=KILL run_split -i r2 "$SRC" "$DEST"
  [ "$status" -eq 137 ]
  [ -d "$DEST/.lock" ]
  [ "$(find "$DEST" -maxdepth 1 -name '.stage.*' | wc -l | tr -d ' ')" = 1 ]
  [ "$(readlink "$DEST/current")" = releases/r1 ]
  [ ! -e "$DEST/releases/r2" ]
  run_split -i r2 "$SRC" "$DEST"
  [ "$status" -eq 75 ]
  rm -rf "$DEST/.lock"
  run_split -i r2 "$SRC" "$DEST"
  [ "$status" -eq 0 ]
  [ "$(readlink "$DEST/current")" = releases/r2 ]
  [ "$(find "$DEST" -maxdepth 1 -name '.stage.*' | wc -l | tr -d ' ')" = 0 ]
}

@test "a run killed after the rename but before the flip converges to the clean-run tree" {
  publish r1
  SNAPSHOT_AT=released SNAPSHOT_SIG=KILL run_split -i r2 "$SRC" "$DEST"
  [ "$status" -eq 137 ]
  [ "$(readlink "$DEST/current")" = releases/r1 ]
  [ -d "$DEST/releases/r2" ]
  rm -rf "$DEST/.lock"
  run_split -i r2 "$SRC" "$DEST"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'have releases/r2\ncurrent -> releases/r2')" ]
  crashed=$(tree_state "$DEST")
  rm -rf "$DEST"
  mkdir "$DEST"
  publish r1
  publish r2
  [ "$(tree_state "$DEST")" = "$crashed" ]
}

@test "a run killed with the new link staged leaves a link the next run sweeps" {
  publish r1
  SNAPSHOT_AT=released SNAPSHOT_SIG=KILL run_split -i r2 "$SRC" "$DEST"
  rm -rf "$DEST/.lock"
  ln -s releases/r2 "$DEST/.current.99999"
  run_split -i r2 "$SRC" "$DEST"
  [ "$status" -eq 0 ]
  [ ! -L "$DEST/.current.99999" ]
  [ "$(find "$DEST" -maxdepth 1 -name '.current.*' | wc -l | tr -d ' ')" = 0 ]
}

@test "the flip renames a new link over current and never unlinks current first" {
  publish r1
  mkdir "$BATS_TEST_TMPDIR/shim"
  # shellcheck disable=SC2016 # the shim's own variables must stay literal
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s/rm.log"\nexec /bin/rm "$@"\n' "$BATS_TEST_TMPDIR" >"$BATS_TEST_TMPDIR/shim/rm"
  chmod +x "$BATS_TEST_TMPDIR/shim/rm"
  PATH="$BATS_TEST_TMPDIR/shim:$PATH" run_split -i r2 "$SRC" "$DEST"
  [ "$status" -eq 0 ]
  [ "$(readlink "$DEST/current")" = releases/r2 ]
  [ -s "$BATS_TEST_TMPDIR/rm.log" ]
  case $(cat "$BATS_TEST_TMPDIR/rm.log") in
    *"$DEST/current"*) false ;;
    *) ;;
  esac
}

@test "a plain mv onto a link to a directory nests the new link, which is why the flip needs -T or -h" {
  mkdir -p "$BATS_TEST_TMPDIR/p/releases/r1" "$BATS_TEST_TMPDIR/p/releases/r2"
  ln -s releases/r1 "$BATS_TEST_TMPDIR/p/current"
  ln -s releases/r2 "$BATS_TEST_TMPDIR/p/new"
  (cd "$BATS_TEST_TMPDIR/p" && mv -f new current)
  [ "$(readlink "$BATS_TEST_TMPDIR/p/current")" = releases/r1 ]
  [ -L "$BATS_TEST_TMPDIR/p/releases/r1/new" ]
}

@test "the script publishes under the shell under test, whichever of the nine families that is" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'echo "${ZSH_VERSION+zsh}"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh | zsh-sh) [ "$output" = zsh ] ;;
    bash | busybox | dash | ksh93 | mksh | posh | yash) [ "$output" = "" ] ;;
    *) false ;;
  esac
  publish r1
  [ "$(cat "$DEST/current/app.txt")" = v1 ]
}

@test "a dry run plans exactly the actions the real run then performs" {
  local plan
  publish r1
  run_split -n -i r2 -k 1 "$SRC" "$DEST"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'would copy releases/r2\nwould link current -> releases/r2\nwould prune releases/r1')" ]
  plan=$(printf '%s\n' "$output" | sed -e 's/^would copy/copied/' -e 's/^would link //' -e 's/^would prune/pruned/')
  run_split -i r2 -k 1 "$SRC" "$DEST"
  [ "$status" -eq 0 ]
  [ "$output" = "$plan" ]
}
