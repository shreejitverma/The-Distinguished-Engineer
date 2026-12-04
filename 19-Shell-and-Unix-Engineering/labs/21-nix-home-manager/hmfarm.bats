#!/usr/bin/env bats
# Tests for the Home Manager activation model (hmfarm.sh) and the shell facts it rests on.
# shellcheck disable=SC2154 # g1 and g2 are assigned by build_gen through printf -v
# shellcheck disable=SC2030,SC2031 # each test runs in its own process, so exported variables do not leak

setup() {
  load ../lib/lab
  HMFARM="$BATS_TEST_DIRNAME/hmfarm.sh"
  SESSVARS="$BATS_TEST_DIRNAME/sessvars.sh"
  export HOME="$BATS_TEST_TMPDIR/home"
  STORE="$BATS_TEST_TMPDIR/store"
  mkdir -p "$HOME"
}

# assert_content FILE EXPECTED: the file holds exactly EXPECTED (trailing newlines ignored).
assert_content() {
  local got
  got=$(cat "$1")
  [ "$got" = "$2" ]
}

# build_gen VAR SPEC...: build a generation and store its path in VAR.
build_gen() {
  local var=$1
  shift
  run_lab "$HMFARM" build "$STORE" "$@"
  [ "$status" -eq 0 ]
  printf -v "$var" '%s' "$output"
}

@test "first switch links each file through the store and creates real parent directories" {
  build_gen g1 '.zshrc=export A=1' '.config/x/y.toml=k = 1'
  run_lab "$HMFARM" switch "$STORE" - "$g1"
  [ "$status" -eq 0 ]
  [ -L "$HOME/.zshrc" ]
  [ -d "$HOME/.config/x" ]
  [ ! -L "$HOME/.config" ]
  case $(readlink "$HOME/.zshrc") in
    "$STORE"/*-home-manager-files/.zshrc) ;;
    *) false ;;
  esac
  assert_content "$HOME/.zshrc" 'export A=1'
  assert_content "$HOME/.config/x/y.toml" 'k = 1'
}

@test "second switch drops orphans, prunes empty parents, repoints survivors and adds new files" {
  build_gen g1 '.zshrc=export A=1' '.a=old' '.config/x/y.toml=k = 1'
  build_gen g2 '.zshrc=export A=2' '.gitconfig=[user]'
  run_lab "$HMFARM" switch "$STORE" - "$g1"
  [ "$status" -eq 0 ]
  before=$(readlink "$HOME/.zshrc")
  run_lab "$HMFARM" switch "$STORE" "$g1" "$g2"
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.a" ] && [ ! -L "$HOME/.a" ]
  [ ! -e "$HOME/.config" ]
  assert_content "$HOME/.zshrc" 'export A=2'
  after=$(readlink "$HOME/.zshrc")
  [ "$after" != "$before" ]
  assert_content "$HOME/.gitconfig" '[user]'
}

@test "pruning stops at a directory that still holds a user file" {
  build_gen g1 '.config/x/y.toml=k = 1'
  build_gen g2 '.zshrc=export A=2'
  run_lab "$HMFARM" switch "$STORE" - "$g1"
  [ "$status" -eq 0 ]
  printf 'mine\n' >"$HOME/.config/x/keep"
  run_lab "$HMFARM" switch "$STORE" "$g1" "$g2"
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.config/x/y.toml" ]
  assert_content "$HOME/.config/x/keep" mine
}

@test "cleanup refuses to delete a link the user repointed outside the store" {
  build_gen g1 '.zshrc=export A=1' '.a=old'
  build_gen g2 '.zshrc=export A=2'
  run_lab "$HMFARM" switch "$STORE" - "$g1"
  [ "$status" -eq 0 ]
  rm "$HOME/.a"
  ln -s "$HOME/mine" "$HOME/.a"
  run_lab "$HMFARM" switch "$STORE" "$g1" "$g2"
  [ "$status" -eq 0 ]
  kept=$(readlink "$HOME/.a")
  [ "$kept" = "$HOME/mine" ]
  [[ $output == *"Path '$HOME/.a' does not link into a Home Manager generation. Skipping delete."* ]]
}

@test "a path that merely looks like a generation but sits outside the store is not owned" {
  build_gen g1 '.zshrc=export A=1' '.a=old'
  build_gen g2 '.zshrc=export A=2'
  run_lab "$HMFARM" switch "$STORE" - "$g1"
  [ "$status" -eq 0 ]
  rm "$HOME/.a"
  mkdir -p "$HOME/zz-home-manager-files"
  ln -s "$HOME/zz-home-manager-files/.a" "$HOME/.a"
  run_lab "$HMFARM" switch "$STORE" "$g1" "$g2"
  [ "$status" -eq 0 ]
  [ -L "$HOME/.a" ]
  [[ $output == *"Skipping delete."* ]]
}

@test "a differing regular file blocks the whole switch before any link is written" {
  printf 'mine\n' >"$HOME/.zshrc"
  build_gen g1 '.zshrc=export A=1' '.gitconfig=[user]'
  run_lab "$HMFARM" switch "$STORE" - "$g1"
  [ "$status" -eq 1 ]
  [[ $output == *"Existing file '$HOME/.zshrc' would be clobbered"* ]]
  [ ! -e "$HOME/.gitconfig" ] && [ ! -L "$HOME/.gitconfig" ]
  assert_content "$HOME/.zshrc" mine
}

@test "a backup extension moves the file aside and links the managed one" {
  printf 'mine\n' >"$HOME/.zshrc"
  build_gen g1 '.zshrc=export A=1'
  export HM_BACKUP_EXT=backup
  run_lab "$HMFARM" switch "$STORE" - "$g1"
  [ "$status" -eq 0 ]
  assert_content "$HOME/.zshrc.backup" mine
  [ -L "$HOME/.zshrc" ]
  assert_content "$HOME/.zshrc" 'export A=1'
}

@test "an existing backup is never clobbered unless overwrite is requested" {
  printf 'mine\n' >"$HOME/.zshrc"
  printf 'older\n' >"$HOME/.zshrc.backup"
  build_gen g1 '.zshrc=export A=1'
  export HM_BACKUP_EXT=backup
  run_lab "$HMFARM" switch "$STORE" - "$g1"
  [ "$status" -eq 1 ]
  [[ $output == *"would be clobbered by backing up"* ]]
  assert_content "$HOME/.zshrc.backup" older
  [ ! -L "$HOME/.zshrc" ]
  export HM_BACKUP_OVERWRITE=1
  run_lab "$HMFARM" switch "$STORE" - "$g1"
  [ "$status" -eq 0 ]
  assert_content "$HOME/.zshrc.backup" mine
  [ -L "$HOME/.zshrc" ]
}

@test "an identical regular file is accepted, stays a regular file, and later cleanup will not delete it" {
  printf 'export A=1\n' >"$HOME/.zshrc"
  build_gen g1 '.zshrc=export A=1'
  build_gen g2 '.gitconfig=[user]'
  run_lab "$HMFARM" switch "$STORE" - "$g1"
  [ "$status" -eq 0 ]
  [[ $output == *"will be skipped since they are the same"* ]]
  [ ! -L "$HOME/.zshrc" ]
  run_lab "$HMFARM" switch "$STORE" "$g1" "$g2"
  [ "$status" -eq 0 ]
  [[ $output == *"Path '$HOME/.zshrc' does not link into a Home Manager generation. Skipping delete."* ]]
  [ -f "$HOME/.zshrc" ]
}

@test "with a backup extension the check says an identical file is skipped but linking still backs it up" {
  printf 'export A=1\n' >"$HOME/.zshrc"
  build_gen g1 '.zshrc=export A=1'
  export HM_BACKUP_EXT=backup
  run_lab "$HMFARM" switch "$STORE" - "$g1"
  [ "$status" -eq 0 ]
  [[ $output == *"will be skipped since they are the same"* ]]
  [ -f "$HOME/.zshrc.backup" ]
  [ -L "$HOME/.zshrc" ]
}

@test "a failure after cleanup loses no link that both generations share" {
  build_gen g1 '.zshrc=export A=1' '.a=old'
  build_gen g2 '.zshrc=export A=2' 'docs/readme=hi'
  run_lab "$HMFARM" switch "$STORE" - "$g1"
  [ "$status" -eq 0 ]
  printf 'in the way\n' >"$HOME/docs"
  run_lab "$HMFARM" switch "$STORE" "$g1" "$g2"
  [ "$status" -ne 0 ]
  [ ! -e "$HOME/.a" ] && [ ! -L "$HOME/.a" ]
  [ -L "$HOME/.zshrc" ]
  case $(cat "$HOME/.zshrc") in
    'export A=1' | 'export A=2') ;;
    *) false ;;
  esac
}

@test "ln -sf into a symlink to a directory links inside it, ln -sfn replaces the link" {
  mkdir "$BATS_TEST_TMPDIR/ln"
  run_lab "$BATS_TEST_DIRNAME/probe-ln.sh" "$BATS_TEST_TMPDIR/ln"
  [ "$status" -eq 0 ]
  [ "$output" = "ln -sf: created real/gen2
after ln -sf: current -> real
after ln -sfn: current -> gen2" ]
}

@test "find -exec with plus keeps a name that contains a newline whole, find piped to read splits it" {
  mkdir "$BATS_TEST_TMPDIR/fnd"
  run_lab "$BATS_TEST_DIRNAME/probe-find.sh" "$BATS_TEST_TMPDIR/fnd"
  [ "$status" -eq 0 ]
  [ "$output" = "find -exec: 2 arguments
find | read: 3 lines" ]
}

@test "readlink -z exists in coreutils and is rejected by the other readlink implementations" {
  mkdir "$BATS_TEST_TMPDIR/rl"
  run_lab "$BATS_TEST_DIRNAME/probe-readlink.sh" "$BATS_TEST_TMPDIR/rl"
  [ "$status" -eq 0 ]
  case $output in
    "flavor=coreutils z=ok bytes=7") ;;
    "flavor=other z=rejected") ;;
    *) false ;;
  esac
}

@test "the once-guard makes a second source of the session file a no-op" {
  run_lab "$SESSVARS" "$BATS_TEST_TMPDIR/vars.sh" /hm/bin:/hm/sbin EDITOR=vi
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'unset __HM_SESS_VARS_SOURCED; PATH=/usr/bin; . "$1"; . "$1"; printf "%s %s\n" "$PATH" "$EDITOR"' sh "$BATS_TEST_TMPDIR/vars.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "/hm/bin:/hm/sbin:/usr/bin vi" ]
}

@test "the guard variable is exported, so a child shell skips the file and misses later edits" {
  run_lab "$SESSVARS" "$BATS_TEST_TMPDIR/vars.sh" /hm/bin EDITOR=vi
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2016 # the expansions belong to the shells under test
  run_lab_c 'unset __HM_SESS_VARS_SOURCED EDITOR; . "$1"; EDITOR=; sh -c ". \"\$1\"; printf \"%s|%s\" \"\${__HM_SESS_VARS_SOURCED-unset}\" \"\${EDITOR-unset}\"" sh "$1"' sh "$BATS_TEST_TMPDIR/vars.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "1|" ]
}

@test "prepending with the colon-plus form adds no empty PATH entry, the naive form does" {
  run_lab "$SESSVARS" "$BATS_TEST_TMPDIR/vars.sh" /hm/bin:/hm/sbin
  [ "$status" -eq 0 ]
  # PATH is restored before printf, which is not a builtin in posh 0.14.1.
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'unset __HM_SESS_VARS_SOURCED; old=$PATH; PATH=; . "$1"; a=$PATH; PATH=; PATH="/hm/bin:/hm/sbin:$PATH"; b=$PATH; PATH=$old; printf "%s|%s\n" "$a" "$b"' sh "$BATS_TEST_TMPDIR/vars.sh"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    yash)
      # yash finds its [ builtin only while PATH holds a [ file, so with PATH empty the file's
      # include guard fails with a diagnostic (status 127) and the rest of the file still runs.
      [ "${#lines[@]}" -eq 2 ]
      [[ ${lines[0]} == *"no such command \`['" ]]
      [ "${lines[1]}" = "/hm/bin:/hm/sbin|/hm/bin:/hm/sbin:" ]
      ;;
    *) [ "$output" = "/hm/bin:/hm/sbin|/hm/bin:/hm/sbin:" ] ;;
  esac
}

@test "a session variable value is shell code: command substitution runs and a stray quote breaks the file" {
  # shellcheck disable=SC2016 # the value must reach the generated file unexpanded
  run_lab "$SESSVARS" "$BATS_TEST_TMPDIR/code.sh" /hm/bin 'GREETING=$(printf pwned)'
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'unset __HM_SESS_VARS_SOURCED; . "$1"; printf "%s\n" "$GREETING"' sh "$BATS_TEST_TMPDIR/code.sh"
  [ "$status" -eq 0 ]
  [ "$output" = pwned ]
  run_lab "$SESSVARS" "$BATS_TEST_TMPDIR/broken.sh" /hm/bin 'GREETING=a"b'
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'unset __HM_SESS_VARS_SOURCED; . "$1" && printf "%s\n" reached' sh "$BATS_TEST_TMPDIR/broken.sh"
  [ "$status" -ne 0 ]
  [[ $output != *reached* ]]
}
