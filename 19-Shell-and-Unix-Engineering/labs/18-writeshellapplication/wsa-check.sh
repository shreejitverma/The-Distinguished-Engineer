#!/bin/sh
# The dry-run half of writeShellApplication's default checkPhase.
# nixpkgs runs `${stdenv.shell} -n -O extglob "$target"` (stdenv.shellDryRun); this does the same
# with the bash on PATH. -X drops `-O extglob` to show what that option is for.
if [ "${1-}" = -X ]; then
  shift
  [ "$#" -eq 1 ] || {
    printf '%s\n' 'usage: wsa-check.sh [-X] SCRIPT' >&2
    exit 64
  }
  exec bash -n "$1"
fi
[ "$#" -eq 1 ] || {
  printf '%s\n' 'usage: wsa-check.sh [-X] SCRIPT' >&2
  exit 64
}
exec bash -n -O extglob "$1"
