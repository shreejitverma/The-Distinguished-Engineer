#!/bin/sh
# stage.sh - stage the nightly *.txt reports and publish them (rescued)
#
# usage: stage.sh [-k] SRCDIR OUTDIR
#   -k  keep the staging directory (debugging); it is removed otherwise
# environment: STAGE_ROOT (default $TMPDIR, else /tmp) holds the staging directory,
#              LIMIT (default 1000) is the size above which a file counts as large.
# exit status: 0 success, 1 runtime failure, 2 usage error.
#
# Behavior contract with the legacy script: the same stdout lines in the same order on
# well-formed input, and the same published files (the staged copies plus MANIFEST).

# This file is a POSIX sh script; pin native zsh to the dialect it was written for.
if [ -n "${ZSH_VERSION-}" ]; then
  emulate -R sh
fi
set -u
# POSIX cd searches CDPATH before the working directory for a relative operand (POSIX.1-2024 cd, step 5), so drop it.
unset CDPATH
LC_ALL=C
export LC_ALL

stage=
keep=

die() {
  printf 'stage.sh: %s\n' "$*" >&2
  exit 1
}

usage() {
  printf 'usage: stage.sh [-k] SRCDIR OUTDIR\n' >&2
  exit 2
}

cleanup() {
  if [ -n "$stage" ] && [ -z "$keep" ]; then
    rm -rf "${stage:?}"
  fi
}

# Top level, not inside main: native zsh runs an EXIT trap set in a function when that function returns.
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

main() {
  while getopts k opt; do
    case $opt in
      k) keep=1 ;;
      *) usage ;;
    esac
  done
  shift $((OPTIND - 1))
  [ $# -eq 2 ] || usage

  limit=${LIMIT:-1000}
  case $limit in
    '' | *[!0-9]*) die "LIMIT must be a non-negative integer: $limit" ;;
    *) ;;
  esac
  [ -d "$1" ] || die "not a directory: $1"
  src=$1
  # Resolve OUTDIR before the cd below, so a relative path keeps its meaning.
  out=$(cd -- "$2" 2>/dev/null && pwd -P) || die "not a directory: $2"
  [ -w "$out" ] || die "not writable: $out"
  nl=$(printf '\nx')
  nl=${nl%x}

  root=${STAGE_ROOT:-${TMPDIR:-/tmp}}
  stage=$(mktemp -d "$root/stage.XXXXXX") || die "cannot create a staging directory under $root"

  cd -- "$src" || die "cannot cd to: $src"
  printf 'staging in %s\n' "$stage"
  count=0
  total=0
  for f in ./*.txt; do
    [ -f "$f" ] || continue
    name=${f#./}
    case $name in
      *"$nl"*) die "refusing a file name that contains a newline: $name" ;;
      *) ;;
    esac
    size=$(wc -c <"$f") || die "cannot read: $name"
    size=$((size + 0))
    if [ "$size" -eq 0 ]; then
      printf 'skipping %s\n' "$name"
      continue
    fi
    cp "$f" "$stage/$name" || die "cannot copy: $name"
    printf '%s %s\n' "$name" "$size" >>"$stage/MANIFEST" || die "cannot write the manifest"
    count=$((count + 1))
    total=$((total + size))
  done

  big=0
  if [ -f "$stage/MANIFEST" ]; then
    while IFS= read -r line; do
      printf '  %s\n' "$line"
      if [ "${line##* }" -gt "$limit" ]; then
        big=$((big + 1))
      fi
    done <"$stage/MANIFEST"
    cp "$stage"/* "$out"/ || die "cannot publish to: $out"
  fi
  printf '%s large files\n' "$big"
  printf 'staged %s files, %s bytes\n' "$count" "$total"
}

main ${1+"$@"}
