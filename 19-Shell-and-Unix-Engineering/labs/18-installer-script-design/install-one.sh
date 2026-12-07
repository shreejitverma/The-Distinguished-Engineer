#!/bin/sh
# Install one verified file into a private prefix: preflight, lock, stage, verify, publish, clean up.
#   install-one.sh install SOURCE PREFIX SHA256
#   install-one.sh uninstall PREFIX
#   install-one.sh digest FILE
# Exit codes: 0 done, 1 runtime failure, 2 usage error, 3 digest mismatch,
#             4 no usable SHA-256 tool, 5 another install holds the lock.
# Every side effect happens inside main, which runs on the last line, so a truncated copy of
# this file defines functions and does nothing.

if [ -n "${ZSH_VERSION-}" ]; then
  emulate -R sh # native zsh fires an EXIT trap set in a function when that function returns (POSIX_TRAPS off)
fi
set -u

stage=''
lock=''

fail() {
  printf 'install-one: %s\n' "$1" >&2
  exit "${2:-1}"
}

usage() {
  fail 'usage: install-one.sh install SOURCE PREFIX SHA256 | uninstall PREFIX | digest FILE' 2
}

# sha256_of FILE: print the lowercase hex SHA-256 of FILE; return 127 when no tool exists.
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    out=$(sha256sum <"$1") || return 1
    printf '%s\n' "${out%% *}"
  elif command -v shasum >/dev/null 2>&1; then
    out=$(shasum -a 256 <"$1") || return 1
    printf '%s\n' "${out%% *}"
  elif command -v openssl >/dev/null 2>&1; then
    out=$(openssl dgst -sha256 <"$1") || return 1
    printf '%s\n' "${out##* }"
  else
    return 127
  fi
}

# cleanup STATUS: runs once on every exit; removes only what this run created.
cleanup() {
  result=$1
  trap - EXIT
  bad=0
  if [ -n "$stage" ]; then
    rm -f "$stage/tool" || bad=1
    rmdir "$stage" || bad=1
  fi
  if [ -n "$lock" ]; then
    rmdir "$lock" || bad=1
  fi
  if [ "$bad" -ne 0 ]; then
    printf 'install-one: cleanup failed\n' >&2
    [ "$result" -ne 0 ] || result=1
  fi
  exit "$result"
}

arm_traps() {
  trap 'cleanup "$?"' EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
}

# check_prefix PATH: absolute, not the root directory, and already present.
check_prefix() {
  case $1 in
    /*) ;;
    *) fail "prefix must be an absolute path: $1" 2 ;;
  esac
  prefix=${1%/}
  [ -n "$prefix" ] || fail 'refusing to use / as the prefix' 2
  [ -d "$prefix" ] || fail "prefix does not exist: $prefix" 1
}

acquire_lock() {
  # mkdir is the atomic test-and-set: it fails if the directory exists.
  if mkdir "$prefix/.install-lock" 2>/dev/null; then
    lock=$prefix/.install-lock
  else
    fail 'another install holds the lock' 5
  fi
}

do_install() {
  source_file=$1
  expected=$3
  case $source_file in
    /*) ;;
    *) fail "source must be an absolute path: $source_file" 2 ;;
  esac
  check_prefix "$2"
  case $expected in
    *[!0-9a-f]* | '') fail 'SHA256 must be 64 lowercase hex digits' 2 ;;
    *) ;;
  esac
  [ "${#expected}" -eq 64 ] || fail 'SHA256 must be 64 lowercase hex digits' 2
  [ -f "$source_file" ] || fail "source is not a regular file: $source_file" 1
  # Preflight: no side effects until the verifier is known to work.
  sha256_of /dev/null >/dev/null 2>&1 || fail 'no usable sha256 tool (need sha256sum, shasum, or openssl)' 4

  umask 077
  arm_traps
  acquire_lock
  target=$prefix/tool
  if [ -L "$target" ] || { [ -e "$target" ] && [ ! -f "$target" ]; }; then
    fail "refusing non-regular destination: $target"
  fi

  # Stage inside the prefix so the final mv is a rename(2) within one filesystem.
  stage=$(mktemp -d "$prefix/.stage.XXXXXX") || fail 'cannot create stage'
  cp "$source_file" "$stage/tool" || fail 'cannot stage file'
  # Verify the private copy, not the original path another process could swap.
  actual=$(sha256_of "$stage/tool") || fail 'cannot hash staged file'
  [ "$actual" = "$expected" ] || fail "digest mismatch: expected $expected, got $actual" 3
  chmod 0755 "$stage/tool" || fail 'cannot set mode'
  mv -f "$stage/tool" "$target" || fail 'cannot publish'
  printf 'published tool\n'
}

do_uninstall() {
  check_prefix "$1"
  arm_traps
  acquire_lock
  target=$prefix/tool
  if [ -d "$target" ] && [ ! -L "$target" ]; then
    fail "refusing to remove a directory: $target"
  fi
  rm -f "${prefix:?}/tool" || fail 'cannot remove'
  printf 'removed tool\n'
}

main() {
  [ "$#" -ge 1 ] || usage
  command_name=$1
  shift
  case $command_name in
    install)
      [ "$#" -eq 3 ] || usage
      do_install "$@"
      ;;
    uninstall)
      [ "$#" -eq 1 ] || usage
      do_uninstall "$@"
      ;;
    digest)
      [ "$#" -eq 1 ] || usage
      [ -f "$1" ] || fail "not a regular file: $1" 1
      sha256_of "$1" || fail 'no usable sha256 tool (need sha256sum, shasum, or openssl)' 4
      ;;
    *) usage ;;
  esac
}

main ${1+"$@"}
