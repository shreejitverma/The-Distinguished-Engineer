#!/bin/sh
# pin.sh - verify, fetch, and run artifacts against a pin file.
#
# Pin file: one entry per line, "<64 hex digits>  <name>" (two spaces) or "<64 hex digits> *<name>".
# Blank lines and lines starting with # are ignored; any other line is an error, never skipped.
#
# Usage:
#   pin.sh verify PINFILE NAME FILE
#   pin.sh fetch  PINFILE NAME OUTFILE FETCHER [ARG...]   (FETCHER writes the artifact to stdout)
#   pin.sh run    PINFILE NAME FILE [ARG...]
#
# Exit status: 0 ok, 1 digest mismatch, 2 usage or pin-file error, 3 fetcher failed.
# PIN_TEST_BETWEEN names a program run between verification and execution in "run"; the lab uses
# it to stand for an attacker who rewrites the original path inside the race window.
set -u

die() {
  code=$1
  shift
  printf 'pin: %s\n' "$*" >&2
  exit "$code"
}

# sha256_of FILE: print the lowercase hex SHA-256 of FILE. The file is read on stdin so its name
# is never parsed by the hash tool and never appears in the output.
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    out=$(sha256sum <"$1") || return 1
  elif command -v shasum >/dev/null 2>&1; then
    out=$(shasum -a 256 <"$1") || return 1
  else
    return 1
  fi
  printf '%s\n' "${out%% *}"
}

# is_sha256 STRING: succeed only for exactly 64 lowercase hex digits (an empty string fails).
is_sha256() {
  case $1 in
    *[!0-9a-f]*) return 1 ;;
    *) ;;
  esac
  [ "${#1}" -eq 64 ]
}

# lookup_pin PINFILE NAME: print the pinned digest for NAME, lowercased.
# Status 0: exactly one entry. 1: no entry. 2: a duplicate entry or a malformed line.
# NAME travels in the environment because awk -v would interpret backslash escapes in it.
lookup_pin() {
  PIN_NAME=$2 awk '
    BEGIN { name = ENVIRON["PIN_NAME"] }
    /^[ \t]*(#|$)/ { next }
    {
      line = $0
      c65 = substr(line, 65, 1)
      c66 = substr(line, 66, 1)
      if (length(line) < 67 || c65 != " " || (c66 != " " && c66 != "*") ||
          substr(line, 1, 64) !~ /^[0-9a-fA-F]+$/ || line ~ /\r/) {
        printf "pin: %s:%d: malformed pin line\n", FILENAME, NR > "/dev/stderr"
        bad = 1
        next
      }
      if (substr(line, 67) == name) {
        n++
        digest = substr(line, 1, 64)
      }
    }
    END {
      if (bad) exit 2
      if (n > 1) {
        printf "pin: %d entries for %s\n", n, name > "/dev/stderr"
        exit 2
      }
      if (n == 0) exit 1
      print tolower(digest)
    }
  ' "$1"
}

# cmd_verify PINFILE NAME FILE
cmd_verify() {
  [ "$#" -eq 3 ] || die 2 'usage: pin.sh verify PINFILE NAME FILE'
  want=$(lookup_pin "$1" "$2")
  rc=$?
  case $rc in
    0) ;;
    1) die 2 "no pin for $2 in $1" ;;
    *) die 2 "unusable pin file $1" ;;
  esac
  got=$(sha256_of "$3") || die 2 "cannot hash $3"
  is_sha256 "$got" || die 2 "the hash tool returned a malformed digest for $3"
  if [ "$got" != "$want" ]; then
    die 1 "MISMATCH $2 want=$want got=$got"
  fi
  printf 'ok %s sha256:%s\n' "$2" "$got"
}

# cmd_fetch PINFILE NAME OUTFILE FETCHER [ARG...]
# The artifact lands in a scratch directory next to OUTFILE and is renamed into place only after
# the fetcher succeeded and the digest matched, so OUTFILE is either absent, old, or verified.
cmd_fetch() {
  [ "$#" -ge 4 ] || die 2 'usage: pin.sh fetch PINFILE NAME OUTFILE FETCHER [ARG...]'
  pins=$1
  name=$2
  out=$3
  shift 3
  outdir=$(dirname -- "$out")
  work=$(mktemp -d "$outdir/.pin.XXXXXX") || die 2 "cannot create a scratch directory in $outdir"
  if ! "$@" >"$work/artifact"; then
    die 3 "fetcher failed: $1"
  fi
  cmd_verify "$pins" "$name" "$work/artifact" >/dev/null
  mv -f "$work/artifact" "$out" || die 2 "cannot move the artifact to $out"
  printf 'ok %s fetched to %s\n' "$name" "$out"
}

# cmd_run PINFILE NAME FILE [ARG...]
# Copy first, verify the copy, run the copy: the bytes that were hashed are the bytes that run.
cmd_run() {
  [ "$#" -ge 3 ] || die 2 'usage: pin.sh run PINFILE NAME FILE [ARG...]'
  pins=$1
  name=$2
  src=$3
  shift 3
  work=$(mktemp -d "${TMPDIR:-/tmp}/pin.XXXXXX") || die 2 'cannot create a scratch directory'
  cp "$src" "$work/artifact" || die 2 "cannot copy $src"
  chmod 0500 "$work/artifact"
  cmd_verify "$pins" "$name" "$work/artifact" >/dev/null
  if [ -n "${PIN_TEST_BETWEEN-}" ]; then
    "$PIN_TEST_BETWEEN" "$src"
  fi
  sh "$work/artifact" ${1+"$@"}
  rc=$?
  rm -rf "$work"
  work=
  exit "$rc"
}

work=
trap 'if [ -n "$work" ]; then rm -rf "$work"; fi' EXIT
trap 'exit 1' HUP INT TERM

[ "$#" -ge 1 ] || die 2 'usage: pin.sh verify|fetch|run ...'
sub=$1
shift
case $sub in
  verify) cmd_verify ${1+"$@"} ;;
  fetch) cmd_fetch ${1+"$@"} ;;
  run) cmd_run ${1+"$@"} ;;
  *) die 2 "unknown subcommand: $sub" ;;
esac
