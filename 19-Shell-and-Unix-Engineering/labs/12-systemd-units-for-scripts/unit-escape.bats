#!/usr/bin/env bats
# Tests for unit-escape.sh, the model of systemd-escape(1) and of the unit-name escaping algorithm
# in systemd.unit(5). The expected strings are the examples printed in those two man pages.

setup() {
  load ../lib/lab
  ESC="$BATS_TEST_DIRNAME/unit-escape.sh"
}

@test "path escape with a suffix matches the systemd-escape(1) mount example" {
  run_lab "$ESC" -p --suffix=mount /tmp//waldi/foobar/
  [ "$status" -eq 0 ]
  [ "$output" = "tmp-waldi-foobar.mount" ]
}

@test "the systemd.unit(5) path example /foo//bar/baz/ becomes foo-bar-baz" {
  run_lab "$ESC" -p /foo//bar/baz/
  [ "$status" -eq 0 ]
  [ "$output" = "foo-bar-baz" ]
}

@test "the root directory escapes to a single dash and back" {
  run_lab "$ESC" -p /
  [ "$status" -eq 0 ]
  [ "$output" = "-" ]
  run_lab "$ESC" -u -p -
  [ "$status" -eq 0 ]
  [ "$output" = "/" ]
}

@test "path unescape adds the leading slash" {
  run_lab "$ESC" -u -p foo-bar-baz
  [ "$status" -eq 0 ]
  [ "$output" = "/foo/bar/baz" ]
}

@test "template mode reproduces the systemd-escape(1) nspawn example" {
  run_lab "$ESC" --template=systemd-nspawn@.service 'My Container 1' containerb container/III
  [ "$status" -eq 0 ]
  [ "$output" = 'systemd-nspawn@My\x20Container\x201.service systemd-nspawn@containerb.service systemd-nspawn@container-III.service' ]
}

@test "non-ASCII bytes and punctuation escape as lowercase hex, as in the Hallochen example" {
  local input
  input=$(printf 'Hall\303\266chen, Meister')
  run_lab "$ESC" "$input"
  [ "$status" -eq 0 ]
  [ "$output" = 'Hall\xc3\xb6chen\x2c\x20Meister' ]
}

@test "unescape restores the exact bytes of the Hallochen example" {
  run_lab "$ESC" -u 'Hall\xc3\xb6chen\x2c\x20Meister'
  [ "$status" -eq 0 ]
  printf '%s' "$output" >"$BATS_TEST_TMPDIR/actual"
  printf 'Hall\303\266chen, Meister' >"$BATS_TEST_TMPDIR/expected"
  cmp "$BATS_TEST_TMPDIR/expected" "$BATS_TEST_TMPDIR/actual"
}

@test "a leading dot is escaped, an inner dot colon and underscore are kept" {
  run_lab "$ESC" .hidden a.b a:b_c
  [ "$status" -eq 0 ]
  [ "$output" = '\x2ehidden a.b a:b_c' ]
}

@test "without -p a slash is only replaced by a dash, nothing is trimmed" {
  run_lab "$ESC" /tmp/x/
  [ "$status" -eq 0 ]
  [ "$output" = "-tmp-x-" ]
}

@test "every byte value 1 to 255 survives escape followed by unescape" {
  local payload i=1 oct
  : >"$BATS_TEST_TMPDIR/payload"
  while [ "$i" -le 255 ]; do
    oct=$(printf '%03o' "$i")
    printf '%b' "\\0$oct" >>"$BATS_TEST_TMPDIR/payload"
    i=$((i + 1))
  done
  payload=$(cat "$BATS_TEST_TMPDIR/payload")
  # Yash decodes argv before the script can set its own byte locale.
  LC_ALL=C run_lab "$ESC" "$payload"
  [ "$status" -eq 0 ]
  local escaped=$output
  # The escaped form uses only characters that are valid in a unit name.
  case $escaped in
    *[!A-Za-z0-9:_.\\-]*) false ;;
    *) ;;
  esac
  LC_ALL=C run_lab "$ESC" -u "$escaped"
  [ "$status" -eq 0 ]
  # The run helper strips trailing newlines; the payload does not end in one (it ends in 0xff).
  printf '%s' "$output" >"$BATS_TEST_TMPDIR/roundtrip"
  cmp "$BATS_TEST_TMPDIR/payload" "$BATS_TEST_TMPDIR/roundtrip"
}

@test "a path with a dot-dot component is rejected" {
  run_lab "$ESC" -p /a/../b
  [ "$status" -eq 1 ]
}

@test "an unknown backslash escape is rejected on unescape" {
  run_lab "$ESC" -u 'a\qb'
  [ "$status" -eq 1 ]
}
