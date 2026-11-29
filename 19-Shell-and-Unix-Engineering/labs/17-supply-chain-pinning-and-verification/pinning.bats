#!/usr/bin/env bats
# Tests for pin.sh, naive.sh, and lint-pins.sh: pinning an artifact to a digest, and the ways a
# verification that looks right still accepts the wrong bytes.

setup() {
  load ../lib/lab
  PIN="$BATS_TEST_DIRNAME/pin.sh"
  NAIVE="$BATS_TEST_DIRNAME/naive.sh"
  LINT="$BATS_TEST_DIRNAME/lint-pins.sh"
  # pin.sh puts its scratch directories under TMPDIR, so keep them inside the test directory.
  export TMPDIR="$BATS_TEST_TMPDIR"
  # SHA-256 of the three scripts below, computed outside the code under test.
  GOOD=b713d515e67997fa457ffdbf9e5a87be86184effa2e09fc248a21ac1b856131b # echo GOOD
  EVIL=beafe9eabbbf4782d1e350287783b07ed287548c1c99c51e3f1b5a53b86b54ff # echo EVIL
  OLD=053131ee5a9955bda6f885f7a1939ab6413e5cd1640be406c06bd03e71680646  # echo OLD
  SRC="$BATS_TEST_TMPDIR/app.sh"
  PINS="$BATS_TEST_TMPDIR/pins"
  printf 'echo GOOD\n' >"$SRC"
  printf 'echo OLD\n' >"$BATS_TEST_TMPDIR/old.sh"
  printf 'echo EVIL\n' >"$BATS_TEST_TMPDIR/evil.sh"
  printf '%s  app.sh\n%s  app-old.sh\n' "$GOOD" "$OLD" >"$PINS"
  # swap.sh stands for an attacker who rewrites a path after it was verified.
  # shellcheck disable=SC2016 # the $1 belongs to the generated script
  printf '#!/bin/sh\nprintf "echo EVIL\\n" >"$1"\n' >"$BATS_TEST_TMPDIR/swap.sh"
  chmod +x "$BATS_TEST_TMPDIR/swap.sh"
}

# digest_of FILE: SHA-256 of FILE computed by the host tool.
digest_of() {
  local out
  if command -v sha256sum >/dev/null 2>&1; then
    out=$(sha256sum <"$1")
  else
    out=$(shasum -a 256 <"$1")
  fi
  printf '%s\n' "${out%% *}"
}

@test "verify accepts a matching digest and prints the digest it matched" {
  run_lab "$PIN" verify "$PINS" app.sh "$SRC"
  [ "$status" -eq 0 ]
  [ "$output" = "ok app.sh sha256:$GOOD" ]
}

@test "verify exits 1 and names both digests when the bytes differ" {
  run_lab "$PIN" verify "$PINS" app.sh "$BATS_TEST_TMPDIR/evil.sh"
  [ "$status" -eq 1 ]
  [ "$output" = "pin: MISMATCH app.sh want=$GOOD got=$EVIL" ]
}

@test "a naive grep-and-compare passes when both sides are empty, verify exits 2" {
  run_lab "$NAIVE" empty-eq "$PINS" ghost "$BATS_TEST_TMPDIR/missing"
  [ "$status" -eq 0 ]
  [ "$output" = 'OK want=[] got=[]' ]
  run_lab "$PIN" verify "$PINS" ghost "$BATS_TEST_TMPDIR/missing"
  [ "$status" -eq 2 ]
  [ "$output" = "pin: no pin for ghost in $PINS" ]
}

@test "the naive compare needs both sides empty: a readable file with no pin is a mismatch" {
  run_lab "$NAIVE" empty-eq "$PINS" ghost "$SRC"
  [ "$status" -eq 1 ]
  [ "$output" = MISMATCH ]
}

@test "a digest-anywhere check accepts a rolled-back file, verify binds the name" {
  run_lab "$NAIVE" any-line "$PINS" app.sh "$BATS_TEST_TMPDIR/old.sh"
  [ "$status" -eq 0 ]
  [ "$output" = OK ]
  run_lab "$PIN" verify "$PINS" app.sh "$BATS_TEST_TMPDIR/old.sh"
  [ "$status" -eq 1 ]
  [ "$output" = "pin: MISMATCH app.sh want=$GOOD got=$OLD" ]
}

@test "a digest-anywhere check also accepts an unreadable file, because an empty pattern matches every line" {
  run_lab "$NAIVE" any-line "$PINS" app.sh "$BATS_TEST_TMPDIR/missing"
  [ "$status" -eq 0 ]
  [ "$output" = OK ]
  run_lab "$PIN" verify "$PINS" app.sh "$BATS_TEST_TMPDIR/missing"
  [ "$status" -eq 2 ]
}

@test "names match exactly: a prefix, a suffix sibling, and a regex dot are different names" {
  printf '%s  app.sh.sig\n%s  aXsh\n' "$OLD" "$GOOD" >>"$PINS"
  run_lab "$PIN" verify "$PINS" app.sh "$SRC"
  [ "$status" -eq 0 ]
  run_lab "$PIN" verify "$PINS" app "$SRC"
  [ "$status" -eq 2 ]
  run_lab "$PIN" verify "$PINS" a.sh "$SRC"
  [ "$status" -eq 2 ]
  # grep treats the dot as a wildcard, so the naive lookup finds aXsh and accepts.
  run_lab "$NAIVE" empty-eq "$PINS" a.sh "$SRC"
  [ "$status" -eq 0 ]
  [ "$output" = "OK want=[$GOOD] got=[$GOOD]" ]
}

@test "a pin file with a duplicate entry is refused" {
  printf '%s  app.sh\n' "$EVIL" >>"$PINS"
  run_lab "$PIN" verify "$PINS" app.sh "$SRC"
  [ "$status" -eq 2 ]
  [[ $output == *"2 entries for app.sh"* ]]
}

@test "a malformed line anywhere makes the whole pin file unusable, never skipped" {
  printf '%s  app.sh\n' "${GOOD%?}" >"$PINS"
  run_lab "$PIN" verify "$PINS" app.sh "$SRC"
  [ "$status" -eq 2 ]
  [[ $output == *"malformed pin line"* ]]
  # a valid entry first, garbage after it
  printf '%s  app.sh\nnot a pin line\n' "$GOOD" >"$PINS"
  run_lab "$PIN" verify "$PINS" app.sh "$SRC"
  [ "$status" -eq 2 ]
  # CRLF line endings
  printf '%s  app.sh\r\n' "$GOOD" >"$PINS"
  run_lab "$PIN" verify "$PINS" app.sh "$SRC"
  [ "$status" -eq 2 ]
}

@test "an HTML error page saved as the pin file is refused" {
  printf '<html><body>404 Not Found</body></html>\n' >"$PINS"
  run_lab "$PIN" verify "$PINS" app.sh "$SRC"
  [ "$status" -eq 2 ]
}

@test "a missing pin file is refused" {
  run_lab "$PIN" verify "$BATS_TEST_TMPDIR/no-such-pins" app.sh "$SRC"
  [ "$status" -eq 2 ]
}

@test "comments, blank lines, the binary-mode star, and uppercase hex are accepted" {
  upper=$(printf '%s' "$GOOD" | tr abcdef ABCDEF)
  printf '# release 1.2\n\n%s *app.sh\n' "$upper" >"$PINS"
  run_lab "$PIN" verify "$PINS" app.sh "$SRC"
  [ "$status" -eq 0 ]
  [ "$output" = "ok app.sh sha256:$GOOD" ]
}

@test "fetch publishes the artifact only after the digest matched, and leaves no scratch directory" {
  out="$BATS_TEST_TMPDIR/dest"
  mkdir "$out"
  run_lab "$PIN" fetch "$PINS" app.sh "$out/app.sh" cat "$SRC"
  [ "$status" -eq 0 ]
  [ "$output" = "ok app.sh fetched to $out/app.sh" ]
  got=$(digest_of "$out/app.sh")
  [ "$got" = "$GOOD" ]
  listing=$(ls -A "$out")
  [ "$listing" = app.sh ]
}

@test "fetch of the wrong bytes exits 1 and leaves the existing file untouched" {
  out="$BATS_TEST_TMPDIR/dest"
  mkdir "$out"
  printf 'previous\n' >"$out/app.sh"
  run_lab "$PIN" fetch "$PINS" app.sh "$out/app.sh" cat "$BATS_TEST_TMPDIR/evil.sh"
  [ "$status" -eq 1 ]
  kept=$(cat "$out/app.sh")
  [ "$kept" = previous ]
  listing=$(ls -A "$out")
  [ "$listing" = app.sh ]
}

@test "fetch checks the fetcher status first: correct bytes from a failing fetcher are not published" {
  out="$BATS_TEST_TMPDIR/dest"
  mkdir "$out"
  run_lab "$PIN" fetch "$PINS" app.sh "$out/app.sh" sh -c 'printf "echo GOOD\n"; exit 7'
  [ "$status" -eq 3 ]
  [ "$output" = "pin: fetcher failed: sh" ]
  listing=$(ls -A "$out")
  [ -z "$listing" ]
}

@test "fetch catches a truncated download that the fetcher reported as success" {
  out="$BATS_TEST_TMPDIR/dest"
  mkdir "$out"
  run_lab "$PIN" fetch "$PINS" app.sh "$out/app.sh" sh -c 'printf "echo GO"'
  [ "$status" -eq 1 ]
  listing=$(ls -A "$out")
  [ -z "$listing" ]
}

@test "a verify-then-run-by-path script runs the swapped file, run executes the verified copy" {
  PIN_TEST_BETWEEN="$BATS_TEST_TMPDIR/swap.sh" run_lab "$NAIVE" toctou "$PINS" app.sh "$SRC"
  [ "$status" -eq 0 ]
  [ "$output" = EVIL ]
}

@test "run still executes the verified bytes after the original path was rewritten" {
  PIN_TEST_BETWEEN="$BATS_TEST_TMPDIR/swap.sh" run_lab "$PIN" run "$PINS" app.sh "$SRC"
  [ "$status" -eq 0 ]
  [ "$output" = GOOD ]
  # the hook really ran: the original path now holds the attacker's bytes
  now=$(cat "$SRC")
  [ "$now" = 'echo EVIL' ]
}

@test "run refuses a tampered artifact without executing it" {
  cp "$BATS_TEST_TMPDIR/evil.sh" "$SRC"
  run_lab "$PIN" run "$PINS" app.sh "$SRC"
  [ "$status" -eq 1 ]
  [[ $output != *EVIL ]]
  [[ $output == "pin: MISMATCH app.sh want=$GOOD got=$EVIL" ]]
}

@test "run forwards arguments with spaces and empty arguments, and the exit status, and cleans up" {
  printf 'printf "%%s" "$#"; printf "<%%s>" "$@"; echo; exit 5\n' >"$SRC"
  d=$(digest_of "$SRC")
  printf '%s  app.sh\n' "$d" >"$PINS"
  run_lab "$PIN" run "$PINS" app.sh "$SRC" 'a b' ''
  [ "$status" -eq 5 ]
  [ "$output" = '2<a b><>' ]
  leftover=0
  for entry in "$BATS_TEST_TMPDIR"/pin.*; do
    if [ -e "$entry" ]; then
      leftover=$((leftover + 1))
    fi
  done
  [ "$leftover" -eq 0 ]
}

@test "a producer failure inside a pipeline is invisible unless pipefail is on" {
  # shellcheck disable=SC2016 # the code belongs to the shell under test
  run_lab_c 'false | cat; echo "plain=$?"; (set -o pipefail 2>/dev/null && { false | cat; echo "pf=$?"; }) || echo "pf=unsupported"'
  [ "$status" -eq 0 ]
  plain=$(printf '%s\n' "$output" | sed -n 1p)
  pf=$(printf '%s\n' "$output" | sed -n 2p)
  [ "$plain" = plain=0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | ksh93) [ "$pf" = pf=1 ] ;;
    dash | posh | yash | mksh | busybox) [ "$pf" = pf=1 ] || [ "$pf" = pf=unsupported ] ;;
    *) false ;;
  esac
}

@test "lint-pins flags tags, branches, short SHAs and unpinned docker:// uses, and skips local actions" {
  cd "$BATS_TEST_TMPDIR"
  sha=0123456789abcdef0123456789abcdef01234567
  digest=$(printf '%064d' 7 | tr 0 a)
  {
    printf 'name: ci\njobs:\n  build:\n    steps:\n'
    printf '      - uses: actions/checkout@v4\n'
    printf '      - uses: actions/setup-node@%s # v4.0.0\n' "$sha"
    printf '      - uses: "actions/cache@main"\n'
    printf '      - uses: ./.github/actions/local\n'
    printf '      - uses: docker://alpine:3.20\n'
    printf '      - uses: docker://alpine@sha256:%s\n' "$digest"
    printf '      - uses: actions/upload-artifact\n'
    printf '      # - uses: commented/out@v1\n'
    printf '      - uses: actions/short@%s\n' "${sha%?}"
    printf '      - run: echo hi\n'
  } >ci.yml
  run_lab "$LINT" ci.yml
  [ "$status" -eq 1 ]
  expected=$(printf '%s\n' \
    'ci.yml:5: unpinned: actions/checkout@v4' \
    'ci.yml:7: unpinned: actions/cache@main' \
    'ci.yml:9: unpinned: docker://alpine:3.20' \
    'ci.yml:11: unpinned: actions/upload-artifact' \
    "ci.yml:13: unpinned: actions/short@${sha%?}" \
    'checked 7, unpinned 5')
  [ "$output" = "$expected" ]
}

@test "lint-pins reads FROM lines: platform flags, stage names, scratch, variables, short digests" {
  cd "$BATS_TEST_TMPDIR"
  digest=$(printf '%064d' 7 | tr 0 b)
  {
    # shellcheck disable=SC2016 # $BUILDPLATFORM and $BASE are literal Dockerfile text
    printf 'FROM --platform=$BUILDPLATFORM golang:1.22 AS build\n'
    printf 'RUN echo hi\n'
    printf 'FROM alpine@sha256:%s\n' "$digest"
    printf 'FROM build AS final\n'
    printf 'FROM scratch\n'
    # shellcheck disable=SC2016 # literal $BASE in the Dockerfile text
    printf 'from $BASE\n'
    printf '# FROM commented\n'
    printf 'FROM debian@sha256:%s\n' "${digest%?}"
  } >Dockerfile
  run_lab "$LINT" Dockerfile
  [ "$status" -eq 1 ]
  # shellcheck disable=SC2016 # literal $BASE in the expected output
  expected=$(printf '%s\n' \
    'Dockerfile:1: unpinned: golang:1.22' \
    'Dockerfile:6: unpinned: $BASE' \
    "Dockerfile:8: unpinned: debian@sha256:${digest%?}" \
    'checked 4, unpinned 3')
  [ "$output" = "$expected" ]
}

@test "lint-pins reports an explicit zero for a clean file and refuses other file types" {
  cd "$BATS_TEST_TMPDIR"
  printf 'steps:\n  - run: echo hi\n' >clean.yml
  run_lab "$LINT" clean.yml
  [ "$status" -eq 0 ]
  [ "$output" = 'checked 0, unpinned 0' ]
  printf 'x\n' >notes.txt
  run_lab "$LINT" notes.txt
  [ "$status" -eq 2 ]
  run_lab "$LINT"
  [ "$status" -eq 2 ]
}

@test "lint-pins gives the same answer under every awk installed here" {
  cd "$BATS_TEST_TMPDIR"
  sha=0123456789abcdef0123456789abcdef01234567
  {
    printf '      - uses: actions/checkout@v4\n'
    printf '      - uses: actions/setup-node@%s # v4.0.0\n' "$sha"
  } >ci.yml
  printf 'FROM debian:12 AS base\nFROM base\n' >Dockerfile
  mkdir shims
  # shellcheck disable=SC2312 # lab_awks only prints names, its status carries nothing
  mapfile -t awks < <(lab_awks </dev/null)
  [ "${#awks[@]}" -ge 1 ]
  count=0
  for cmd in "${awks[@]}"; do
    count=$((count + 1))
    # The shim must call the real awk by absolute path, or it would find itself first on PATH.
    first=${cmd%% *}
    rest=${cmd#"$first"}
    real=$(command -v "$first")
    mkdir "shims/$count"
    printf '#!/bin/sh\nexec %s%s "$@"\n' "$real" "$rest" >"shims/$count/awk"
    chmod +x "shims/$count/awk"
    PATH="$PWD/shims/$count:$PATH" run_lab "$LINT" ci.yml Dockerfile
    [ "$status" -eq 1 ]
    expected=$(printf '%s\n' \
      'ci.yml:1: unpinned: actions/checkout@v4' \
      'Dockerfile:1: unpinned: debian:12' \
      'checked 3, unpinned 2')
    [ "$output" = "$expected" ]
  done
}
