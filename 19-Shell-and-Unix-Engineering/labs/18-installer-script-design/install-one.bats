#!/usr/bin/env bats
# shellcheck disable=SC2016 # stub bodies and -c strings are meant for the shell that runs them
# Tests for install-one.sh: verify, stage, publish atomically, clean up, and refuse unsafe input.
# Every script runs through run_lab or run_lab_c so the matrix can swap the shell (LAB_SHELL).

setup() {
  load ../lib/lab
  installer="$BATS_TEST_DIRNAME/install-one.sh"
  prefix="$BATS_TEST_TMPDIR/private prefix"
  payload="$BATS_TEST_TMPDIR/build [new]"
  target="$prefix/tool"
  TMPDIR="$BATS_TEST_TMPDIR"
  export TMPDIR
  mkdir "$prefix"
  printf '%s\000%s\n' 'release' 'two' >"$payload"
  digest=$(host_sha256 "$payload")
}

# host_sha256 FILE: SHA-256 of FILE from the host, independent of the script under test.
host_sha256() {
  local out
  if command -v sha256sum >/dev/null 2>&1; then
    out=$(sha256sum <"$1")
  else
    out=$(shasum -a 256 <"$1")
  fi
  printf '%s\n' "${out%% *}"
}

# assert_clean: no lock and no stage directory left in the prefix.
assert_clean() {
  local candidate
  [ ! -e "$prefix/.install-lock" ] || return 1
  for candidate in "$prefix"/.stage.*; do
    [ ! -e "$candidate" ] || return 1
  done
}

# stub NAME BODY: put an executable stub named NAME first on PATH for the next command.
stub() {
  mkdir -p "$BATS_TEST_TMPDIR/stubs"
  printf '#!/bin/sh\n%s\n' "$2" >"$BATS_TEST_TMPDIR/stubs/$1"
  chmod +x "$BATS_TEST_TMPDIR/stubs/$1"
}

@test "digest matches the published SHA-256 vectors for abc and the empty file" {
  printf 'abc' >"$BATS_TEST_TMPDIR/abc"
  : >"$BATS_TEST_TMPDIR/empty"
  run_lab "$installer" digest "$BATS_TEST_TMPDIR/abc"
  [ "$status" -eq 0 ]
  [ "$output" = 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad' ]
  run_lab "$installer" digest "$BATS_TEST_TMPDIR/empty"
  [ "$status" -eq 0 ]
  [ "$output" = 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855' ]
}

@test "install publishes the exact bytes with mode 0755 even under umask 077" {
  umask 077
  run_lab "$installer" install "$payload" "$prefix" "$digest"
  [ "$status" -eq 0 ]
  [ "$output" = 'published tool' ]
  cmp -s "$payload" "$target"
  mode=$(ls -l "$target")
  [ "${mode:0:10}" = '-rwxr-xr-x' ]
  assert_clean
}

@test "a digest mismatch exits 3 and publishes nothing" {
  wrong=$(printf '%064d' 0)
  run_lab "$installer" install "$payload" "$prefix" "$wrong"
  [ "$status" -eq 3 ]
  [[ "$output" == *'digest mismatch'* ]]
  [ ! -e "$target" ]
  assert_clean
}

@test "a digest mismatch leaves the previous release live" {
  printf '%s\n' 'release one' >"$target"
  wrong=$(printf '%064d' 0)
  run_lab "$installer" install "$payload" "$prefix" "$wrong"
  [ "$status" -eq 3 ]
  old=$(cat "$target")
  [ "$old" = 'release one' ]
  assert_clean
}

@test "the staged copy is verified, so a copy that corrupts bytes cannot be published" {
  # The stub cp ignores its source; if the script hashed SOURCE it would pass and publish garbage.
  stub cp 'printf "corrupted-in-copy\n" >"$2"'
  PATH="$BATS_TEST_TMPDIR/stubs:$PATH" run_lab "$installer" install "$payload" "$prefix" "$digest"
  [ "$status" -eq 3 ]
  [ ! -e "$target" ]
  assert_clean
}

# path_without_sha256: print a one-directory PATH that links every command on PATH, first match
# wins as in a PATH search, except sha256sum, shasum and openssl. An empty PATH would hide them too,
# but yash runs a regular built-in such as [ or printf only when PATH finds a command of that name,
# so under yash an empty PATH breaks the installer before it reaches its hash-tool check.
path_without_sha256() {
  local fake="$BATS_TEST_TMPDIR/no-sha256-path" dir entry name
  local -a dirs links
  mkdir "$fake"
  IFS=: read -r -a dirs <<<"$PATH"
  for dir in "${dirs[@]}"; do
    [ -d "$dir" ] || continue
    links=()
    for entry in "$dir"/*; do
      name=${entry##*/}
      case $name in sha256sum | shasum | openssl) continue ;; *) ;; esac
      [ -x "$entry" ] && [ ! -e "$fake/$name" ] && [ ! -L "$fake/$name" ] || continue
      links+=("$entry")
    done
    [ "${#links[@]}" -eq 0 ] || ln -s "${links[@]}" "$fake/"
  done
  printf '%s\n' "$fake"
}

@test "with no SHA-256 tool the install exits 4 before taking the lock" {
  no_sha=$(path_without_sha256)
  [ ! -e "$no_sha/sha256sum" ] && [ ! -e "$no_sha/shasum" ] && [ ! -e "$no_sha/openssl" ]
  [ -e "$no_sha/mkdir" ] # the rest of the userland is still there
  lab_shell_words
  shell_path=$(command -v "${LAB_SHELL_WORDS[0]}")
  # The shell is started by absolute path, then sees only the PATH without the hash tools.
  run_lab_c 'PATH=$1; export PATH; shift; exec "$@"' _ "$no_sha" \
    "$shell_path" "${LAB_SHELL_WORDS[@]:1}" "$installer" install "$payload" "$prefix" "$digest"
  [ "$status" -eq 4 ]
  [ ! -e "$target" ]
  assert_clean
}

@test "replacing a release leaves a descriptor open on the old file intact" {
  printf '%s\n' 'release one' >"$target"
  exec 8<"$target"
  run_lab "$installer" install "$payload" "$prefix" "$digest"
  [ "$status" -eq 0 ]
  old=$(cat <&8)
  exec 8<&-
  [ "$old" = 'release one' ]
  cmp -s "$payload" "$target"
  assert_clean
}

@test "a held lock exits 5 and survives, and the live file is untouched" {
  mkdir "$prefix/.install-lock"
  printf '%s\n' 'release one' >"$target"
  run_lab "$installer" install "$payload" "$prefix" "$digest"
  [ "$status" -eq 5 ]
  [[ "$output" == *'another install holds the lock'* ]]
  [ -d "$prefix/.install-lock" ]
  old=$(cat "$target")
  [ "$old" = 'release one' ]
}

@test "a symlink at the destination is refused and its directory is not written into" {
  mkdir "$BATS_TEST_TMPDIR/other"
  ln -s "$BATS_TEST_TMPDIR/other" "$target"
  run_lab "$installer" install "$payload" "$prefix" "$digest"
  [ "$status" -eq 1 ]
  [[ "$output" == *'refusing non-regular destination'* ]]
  [ -L "$target" ]
  [ ! -e "$BATS_TEST_TMPDIR/other/tool" ]
  assert_clean
}

@test "a failed publish keeps the old file and the exit trap removes the stage and lock" {
  stub mv 'exit 1'
  printf '%s\n' 'release one' >"$target"
  PATH="$BATS_TEST_TMPDIR/stubs:$PATH" run_lab "$installer" install "$payload" "$prefix" "$digest"
  [ "$status" -eq 1 ]
  [[ "$output" == *'cannot publish'* ]]
  old=$(cat "$target")
  [ "$old" = 'release one' ]
  assert_clean
}

@test "SIGTERM during the publish step exits 143 and still cleans up" {
  # The stub signals its parent, the installer's shell; the trap runs when the stub returns.
  stub mv 'kill -TERM "$PPID"; exit 0'
  printf '%s\n' 'release one' >"$target"
  PATH="$BATS_TEST_TMPDIR/stubs:$PATH" run_lab "$installer" install "$payload" "$prefix" "$digest"
  [ "$status" -eq 143 ]
  [[ "$output" != *'published tool'* ]]
  old=$(cat "$target")
  [ "$old" = 'release one' ]
  assert_clean
}

@test "the stage directory is private (mode 0700) even when the caller's umask is 000" {
  stub mv 'ls -ld "${2%/*}" >"$BATS_TEST_TMPDIR/stage-mode"; exec /bin/mv "$@"'
  umask 000
  PATH="$BATS_TEST_TMPDIR/stubs:$PATH" run_lab "$installer" install "$payload" "$prefix" "$digest"
  [ "$status" -eq 0 ]
  mode=$(cat "$BATS_TEST_TMPDIR/stage-mode")
  [ "${mode:0:10}" = 'drwx------' ]
}

@test "a relative source path is rejected with exit 2 before anything happens" {
  run_lab "$installer" install '-n' "$prefix" "$digest"
  [ "$status" -eq 2 ]
  [[ "$output" == *'absolute path'* ]]
  assert_clean
}

@test "the root directory and a missing prefix are refused" {
  run_lab "$installer" install "$payload" / "$digest"
  [ "$status" -eq 2 ]
  run_lab "$installer" install "$payload" "$BATS_TEST_TMPDIR/no-such-prefix" "$digest"
  [ "$status" -eq 1 ]
}

@test "an uppercase or short digest is a usage error, not a mismatch" {
  run_lab "$installer" install "$payload" "$prefix" "ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789"
  [ "$status" -eq 2 ]
  run_lab "$installer" install "$payload" "$prefix" abc
  [ "$status" -eq 2 ]
  assert_clean
}

@test "uninstall removes the file, is idempotent, and refuses a directory" {
  run_lab "$installer" install "$payload" "$prefix" "$digest"
  [ "$status" -eq 0 ]
  run_lab "$installer" uninstall "$prefix"
  [ "$status" -eq 0 ]
  [ "$output" = 'removed tool' ]
  [ ! -e "$target" ]
  run_lab "$installer" uninstall "$prefix"
  [ "$status" -eq 0 ]
  mkdir "$target"
  run_lab "$installer" uninstall "$prefix"
  [ "$status" -eq 1 ]
  [ -d "$target" ]
  assert_clean
}

@test "a copy of the installer cut at any line boundary before the last line does nothing" {
  local total n cut
  total=$(wc -l <"$installer")
  total=$((total))
  cut="$BATS_TEST_TMPDIR/cut.sh"
  for ((n = 1; n < total; n++)); do
    head -n "$n" "$installer" >"$cut"
    run_lab "$cut" install "$payload" "$prefix" "$digest"
    [ ! -e "$target" ] || {
      echo "cut at line $n published"
      return 1
    }
    assert_clean
  done
  # The full file, with the final call, does publish.
  head -n "$total" "$installer" >"$cut"
  run_lab "$cut" install "$payload" "$prefix" "$digest"
  [ "$status" -eq 0 ]
  [ -f "$target" ]
}
