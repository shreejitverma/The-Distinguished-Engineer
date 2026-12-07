#!/usr/bin/env bats
# Tests for profile-block.sh: idempotent, reversible edits of a startup file, in place.
# shellcheck disable=SC2016 # the text stored in a profile is literal on purpose
# Every script runs through run_lab or run_lab_c so the matrix can swap the shell (LAB_SHELL).

setup() {
  load ../lib/lab
  block="$BATS_TEST_DIRNAME/profile-block.sh"
  rc="$BATS_TEST_TMPDIR/rc file"
  TMPDIR="$BATS_TEST_TMPDIR"
  export TMPDIR
  line='. "$HOME/.myapp/env"'
}

# mode_of FILE: the ten-character mode string from ls -ld, without ACL or xattr suffixes.
mode_of() {
  local out
  out=$(ls -ld "$1")
  printf '%s\n' "${out:0:10}"
}

@test "add appends one marked block and a second add changes nothing" {
  printf 'export EDITOR=vi\n' >"$rc"
  run_lab "$block" add "$rc" myapp "$line"
  [ "$status" -eq 0 ]
  [ "$output" = 'added' ]
  cp "$rc" "$BATS_TEST_TMPDIR/after-first"
  run_lab "$block" add "$rc" myapp "$line"
  [ "$status" -eq 0 ]
  [ "$output" = 'already present' ]
  cmp -s "$rc" "$BATS_TEST_TMPDIR/after-first"
  printf 'export EDITOR=vi\n# >>> myapp >>>\n. "$HOME/.myapp/env"\n# <<< myapp <<<\n' >"$BATS_TEST_TMPDIR/expected"
  cmp "$BATS_TEST_TMPDIR/expected" "$rc"
}

@test "add creates a missing file" {
  run_lab "$block" add "$rc" myapp "$line"
  [ "$status" -eq 0 ]
  printf '# >>> myapp >>>\n. "$HOME/.myapp/env"\n# <<< myapp <<<\n' >"$BATS_TEST_TMPDIR/expected"
  cmp "$BATS_TEST_TMPDIR/expected" "$rc"
}

@test "a last line without a newline is not glued to the begin marker" {
  printf 'export EDITOR=vi' >"$rc"
  run_lab "$block" add "$rc" myapp "$line"
  [ "$status" -eq 0 ]
  printf 'export EDITOR=vi\n# >>> myapp >>>\n. "$HOME/.myapp/env"\n# <<< myapp <<<\n' >"$BATS_TEST_TMPDIR/expected"
  cmp "$BATS_TEST_TMPDIR/expected" "$rc"
}

@test "remove restores the original bytes when the file ended with a newline" {
  printf 'export EDITOR=vi\nalias ll="ls -l"\n' >"$rc"
  cp "$rc" "$BATS_TEST_TMPDIR/original"
  run_lab "$block" add "$rc" myapp "$line"
  [ "$status" -eq 0 ]
  run_lab "$block" remove "$rc" myapp
  [ "$status" -eq 0 ]
  [ "$output" = 'removed' ]
  cmp -s "$rc" "$BATS_TEST_TMPDIR/original"
  run_lab "$block" remove "$rc" myapp
  [ "$output" = 'not present' ]
}

@test "remove leaves another block with a different ID alone" {
  run_lab "$block" add "$rc" one 'echo one'
  run_lab "$block" add "$rc" two 'echo two'
  run_lab "$block" remove "$rc" one
  [ "$status" -eq 0 ]
  printf '# >>> two >>>\necho two\n# <<< two <<<\n' >"$BATS_TEST_TMPDIR/expected"
  cmp "$BATS_TEST_TMPDIR/expected" "$rc"
}

@test "an unterminated block is refused and the file is left byte for byte" {
  printf 'keep\n# >>> myapp >>>\n. "$HOME/.myapp/env"\nhand-written line below\n' >"$rc"
  cp "$rc" "$BATS_TEST_TMPDIR/before"
  run_lab "$block" remove "$rc" myapp
  [ "$status" -eq 1 ]
  [[ "$output" == *'no end marker'* ]]
  cmp -s "$rc" "$BATS_TEST_TMPDIR/before"
}

@test "a symlinked startup file stays a symlink and the real file is edited" {
  printf 'export EDITOR=vi\n' >"$BATS_TEST_TMPDIR/real-rc"
  ln -s "$BATS_TEST_TMPDIR/real-rc" "$rc"
  run_lab "$block" add "$rc" myapp "$line"
  [ "$status" -eq 0 ]
  [ -L "$rc" ]
  grep -qxF '# >>> myapp >>>' "$BATS_TEST_TMPDIR/real-rc"
  run_lab "$block" remove "$rc" myapp
  [ "$status" -eq 0 ]
  [ -L "$rc" ]
  actual=$(cat "$BATS_TEST_TMPDIR/real-rc")
  [ "$actual" = 'export EDITOR=vi' ]
}

@test "add and remove keep the file's mode" {
  printf 'export EDITOR=vi\n' >"$rc"
  chmod 0640 "$rc"
  run_lab "$block" add "$rc" myapp "$line"
  file_mode=$(mode_of "$rc")
  [ "$file_mode" = '-rw-r-----' ]
  run_lab "$block" remove "$rc" myapp
  file_mode=$(mode_of "$rc")
  [ "$file_mode" = '-rw-r-----' ]
}

@test "a bad ID or wrong arguments are usage errors" {
  run_lab "$block" add "$rc" 'bad id' "$line"
  [ "$status" -eq 2 ]
  run_lab "$block" add "$rc" 'a.b' "$line"
  [ "$status" -eq 2 ]
  run_lab "$block" remove "$rc"
  [ "$status" -eq 2 ]
  run_lab "$block" frobnicate
  [ "$status" -eq 2 ]
  [ ! -e "$rc" ]
}

@test "the PATH guard in the block adds the directory once however often it is sourced" {
  home="$BATS_TEST_TMPDIR/home"
  mkdir -p "$home/.local/bin"
  guard='case ":${PATH}:" in *":$HOME/.local/bin:"*) ;; *) PATH="$HOME/.local/bin:$PATH"; export PATH ;; esac'
  run_lab "$block" add "$rc" myapp "$guard"
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2016 # the expansions run in the shell under test
  run_lab_c 'HOME=$1; PATH=/usr/bin:/bin; . "$2"; . "$2"; . "$2"; printf "%s\n" "$PATH"' _ "$home" "$rc"
  [ "$status" -eq 0 ]
  [ "$output" = "$home/.local/bin:/usr/bin:/bin" ]
}
