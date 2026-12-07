#!/usr/bin/env bats
# shellcheck disable=SC2016 # literal shell source is the fixture or expected formatter output
# Tests for shfmt mechanics: canonicalization, simplification, dialects, EditorConfig, here-documents, and write mode.
# Every test compares shfmt's complete output or checks each expected fragment separately, so a missing behavior fails it.

setup_file() {
  if ! command -v shfmt >/dev/null 2>&1; then
    printf '%s\n' '14-shfmt requires shfmt on PATH (the gate uses v3.14.1).' >&2
    return 1
  fi
}

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/shfmt_probe.sh"
  # SHFMT_MINOR: the minor version of the shfmt on PATH (14 for v3.14.1); 3.15.0 changed the posix dialect checks.
  local version
  version=$(shfmt --version)
  [[ $version =~ ^v?3\.([0-9]+)\. ]]
  SHFMT_MINOR=${BASH_REMATCH[1]}
}

# assert_contains TEXT FRAGMENT: fail, showing both, unless TEXT contains FRAGMENT.
assert_contains() {
  case $1 in
    *"$2"*) ;;
    *)
      printf 'missing fragment: %s\nin output: %s\n' "$2" "$1" >&2
      return 1
      ;;
  esac
}

@test "shfmt canonicalizes backticks to dollar-paren, re-indents, and spaces redirects" {
  run_lab "$PROBE" canonicalize
  [ "$status" -eq 0 ]
  expected='f() {
  x=$(echo "val")
  cat < input.txt >&2
}'
  [ "$output" = "$expected" ]
}

@test "shfmt -s removes redundant parentheses, dollar signs in arithmetic, subshells, and test negation" {
  run_lab "$PROBE" simplify
  [ "$status" -eq 0 ]
  expected='if [[ -z $var ]]; then
  echo $((1 + x))
  out=$(date)
fi'
  [ "$output" = "$expected" ]
}

@test "shfmt -s keeps the quoted pattern operand and the dollar in array subscripts" {
  run_lab "$PROBE" simplify-keeps
  [ "$status" -eq 0 ]
  expected='[[ $a == "$b" ]]
[[ $a =~ "$b" ]]
[[ $a == x ]]
((a[$i]))
echo $((x[$i] + j))'
  [ "$output" = "$expected" ]
}

@test "shfmt -p rejects bash array assignments with a dialect error" {
  run_lab "$PROBE" posix-validate arrays
  [ "$status" -eq 1 ]
  assert_contains "$output" '1:3: arrays are a bash/mksh/zsh feature; tried parsing as posix'
}

@test "shfmt -p rejects bash here-strings with a dialect error" {
  run_lab "$PROBE" posix-validate herestring
  [ "$status" -eq 1 ]
  assert_contains "$output" '1:6: herestrings are a bash/mksh/zsh feature; tried parsing as posix'
}

@test "shfmt -p rejects the function keyword with a dialect error" {
  run_lab "$PROBE" posix-validate function_keyword
  [ "$status" -eq 1 ]
  if [ "$SHFMT_MINOR" -ge 15 ]; then
    # 3.15.0 rejects the reserved word itself (mvdan/sh #1092).
    assert_contains "$output" '1:1: `function` declarations are a bash/mksh/zsh feature; tried parsing as posix'
  else
    # 3.14 parses `function f` as a simple command and fails only at the `{` in column 12.
    assert_contains "$output" '1:12: the "function" builtin is a bash feature; tried parsing as posix'
  fi
}

@test "shfmt -p rejects C-style for loops with a dialect error" {
  run_lab "$PROBE" posix-validate c_style_for
  [ "$status" -eq 1 ]
  assert_contains "$output" 'c-style fors are a bash/zsh feature; tried parsing as posix'
}

@test "shfmt -p parses [[ as an ordinary command before 3.15 and rejects it from 3.15" {
  run_lab "$PROBE" posix-validate dbracket
  if [ "$SHFMT_MINOR" -ge 15 ]; then
    [ "$status" -eq 1 ]
    [ "$output" = '<standard input>:1:1: `[[ ]]` tests are a bash/mksh/zsh feature; tried parsing as posix' ]
  else
    [ "$status" -eq 0 ]
    [ "$output" = '[[ $a == b && -n $c ]]' ]
  fi
}

@test "shfmt -p tokenizes dollar-single-quotes as literal dollar plus single-quoted word" {
  run_lab "$PROBE" posix-validate dollar_squote_plain
  [ "$status" -eq 0 ]
  expected="echo \$'a\\tb'"
  [ "$output" = "$expected" ]

  run_lab "$PROBE" posix-validate dollar_squote_escaped
  [ "$status" -eq 1 ]
  assert_contains "$output" "1:13: reached EOF without closing quote \`'\`"
}

@test "shfmt picks the posix dialect from a sh shebang and rejects arrays" {
  run_lab "$PROBE" dialect shebang-posix
  [ "$status" -eq 1 ]
  assert_contains "$output" 'arrays are a bash/mksh/zsh feature; tried parsing as posix'
  assert_contains "$output" 'parsed as posix via -ln=auto'
}

@test "shfmt picks the bash dialect from a bash shebang and accepts arrays" {
  run_lab "$PROBE" dialect shebang-bash
  [ "$status" -eq 0 ]
  [ "$output" = '#!/bin/bash
a=(1 2)' ]
}

@test "shfmt falls back to bash when there is no extension and no shebang" {
  run_lab "$PROBE" dialect fallback-bash
  [ "$status" -eq 0 ]
  [ "$output" = 'a=(1 2)' ]
}

@test "shfmt resolves .editorconfig: indent, switch_case_indent, and space_redirects all apply" {
  tdir="$BATS_TEST_TMPDIR/ec_test"
  mkdir -p "$tdir"
  cat <<'EOF' >"$tdir/.editorconfig"
root = true

[*.sh]
indent_style = space
indent_size = 2
switch_case_indent = true
space_redirects = true
EOF
  printf 'case $v in\nopt)\necho a>out\n;;\nesac\n' >"$tdir/test.sh"

  run_lab "$PROBE" editorconfig "$tdir"
  [ "$status" -eq 0 ]
  expected='case $v in
  opt)
    echo a > out
    ;;
esac'
  [ "$output" = "$expected" ]
}

@test "any printer flag on the command line switches EditorConfig off entirely" {
  tdir="$BATS_TEST_TMPDIR/ec_flag_test"
  mkdir -p "$tdir"
  cat <<'EOF' >"$tdir/.editorconfig"
root = true

[*.sh]
indent_style = space
indent_size = 2
space_redirects = true
EOF
  printf 'echo a>out\n' >"$tdir/test.sh"

  run_lab "$PROBE" editorconfig "$tdir"
  [ "$status" -eq 0 ]
  [ "$output" = 'echo a > out' ]

  run_lab "$PROBE" editorconfig-flag "$tdir"
  [ "$status" -eq 0 ]
  [ "$output" = 'echo a >out' ]
}

@test "shfmt keeps tabs in a <<- here-document: re-indented with tabs, or left verbatim with space indent" {
  run_lab "$PROBE" heredoc tabs
  [ "$status" -eq 0 ]
  expected=$(printf 'f() {\n\tif true; then\n\t\tcat <<-EOT\n\t\t\tbody\n\t\t\t\tdeeper\n\t\tEOT\n\tfi\n}\n')
  [ "$output" = "$expected" ]

  run_lab "$PROBE" heredoc spaces
  [ "$status" -eq 0 ]
  expected=$(printf 'f() {\n  if true; then\n    cat <<-EOT\n\t\tbody\n\t\t\tdeeper\n\tEOT\n  fi\n}\n')
  [ "$output" = "$expected" ]
}

@test "shfmt rejects bytes that are not valid UTF-8" {
  run_lab "$PROBE" utf8
  [ "$status" -eq 1 ]
  [ "$output" = '<standard input>:1:6: invalid UTF-8 encoding' ]
}

@test "shfmt -d prints a unified diff and exits 1 when formatting differs" {
  run_lab "$PROBE" diff
  [ "$status" -eq 1 ]
  assert_contains "$output" '--- <standard input>.orig'
  assert_contains "$output" '+++ <standard input>'
  assert_contains "$output" '-echo  x'
  assert_contains "$output" '+echo x'
}

@test "shfmt -w refuses to replace a symbolic link whose target needs formatting" {
  tdir="$BATS_TEST_TMPDIR/symlink_test"
  mkdir -p "$tdir"
  printf 'echo  "unformatted"\n' >"$tdir/target.sh"
  ln -s "$tdir/target.sh" "$tdir/link.sh"

  run_lab "$PROBE" symlink-guard "$tdir/link.sh"
  [ "$status" -eq 1 ]
  [ "$output" = "refusing to atomically replace \"$tdir/link.sh\" with a regular file as it is not one already" ]
  # The target is untouched and the link is still a link.
  target=$(cat "$tdir/target.sh")
  [ "$target" = 'echo  "unformatted"' ]
  [ -L "$tdir/link.sh" ]
}

@test "shfmt -w on a symbolic link to an already formatted file succeeds and writes nothing" {
  tdir="$BATS_TEST_TMPDIR/symlink_clean_test"
  mkdir -p "$tdir"
  printf 'echo "formatted"\n' >"$tdir/target.sh"
  ln -s "$tdir/target.sh" "$tdir/link.sh"

  run_lab "$PROBE" symlink-guard "$tdir/link.sh"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -L "$tdir/link.sh" ]
}
