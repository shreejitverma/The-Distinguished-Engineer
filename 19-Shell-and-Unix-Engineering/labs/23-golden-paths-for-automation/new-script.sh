#!/bin/sh
# golden-path: v1
# new-script.sh - scaffold a script that follows the golden path contract.
# The framework (options, exit codes, dry run, cleanup) is emitted verbatim; only the body of
# do_work is the caller's, taken from -b FILE or a placeholder.
set -eu

PROG=${0##*/}
GOLDEN_VERSION=1

usage() {
  printf 'Usage: %s [-h] [-b BODYFILE] [-p PURPOSE] PATH\n' "$PROG"
  printf '  -b FILE     use FILE as the body of do_work instead of the placeholder\n'
  printf '  -p PURPOSE  one-line description for the header comment\n'
  printf '  -h          print this help to stdout and exit 0\n'
  printf 'Refuses to overwrite PATH. Exit status: 0 ok, 1 failure, 2 usage.\n'
}

die() {
  printf '%s: error: %s\n' "$PROG" "$1" >&2
  exit "${2:-1}"
}

emit_head() {
  printf '#!/bin/sh\n'
  printf '# golden-path: v%s\n' "$GOLDEN_VERSION"
  printf '# %s - %s\n' "$1" "$2"
  cat <<'EOF'
set -eu

PROG=${0##*/}
dry_run=0
workdir=

usage() {
  printf 'Usage: %s [-hn] [ARG...]\n' "$PROG"
  printf '  -h  print this help to stdout and exit 0\n'
  printf '  -n  dry run: print each mutating command instead of running it\n'
}

log() {
  printf '%s: %s\n' "$PROG" "$*" >&2
}

die() {
  log "error: $1"
  exit "${2:-1}"
}

run() {
  if [ "$dry_run" -eq 1 ]; then
    printf '+ %s\n' "$*"
  else
    "$@"
  fi
}

cleanup() {
  if [ -n "$workdir" ]; then
    rm -rf -- "$workdir"
  fi
}

exit_on_signal() {
  trap - EXIT
  cleanup || :
  exit "$1"
}

trap cleanup EXIT
trap 'exit_on_signal 129' HUP
trap 'exit_on_signal 130' INT
trap 'exit_on_signal 143' TERM

do_work() {
EOF
}

emit_placeholder() {
  cat <<'EOF'
  for arg; do
    run printf 'item=%s\n' "$arg"
  done
EOF
}

emit_tail() {
  cat <<'EOF'
}

main() {
  while getopts hn opt; do
    case $opt in
      h)
        usage
        exit 0
        ;;
      n) dry_run=1 ;;
      *)
        usage >&2
        exit 2
        ;;
    esac
  done
  shift $((OPTIND - 1))
  workdir=$(mktemp -d "${TMPDIR:-/tmp}/$PROG.XXXXXX") || die "cannot create a work directory"
  do_work ${1+"$@"}
}

main ${1+"$@"}
EOF
}

main() {
  body=
  purpose='TODO: describe what this script does'
  while getopts b:hp: opt; do
    case $opt in
      b) body=$OPTARG ;;
      h)
        usage
        exit 0
        ;;
      p) purpose=$OPTARG ;;
      *)
        usage >&2
        exit 2
        ;;
    esac
  done
  shift $((OPTIND - 1))
  [ "$#" -eq 1 ] || {
    usage >&2
    exit 2
  }
  target=$1
  if [ -n "$body" ] && [ ! -r "$body" ]; then
    die "cannot read body file: $body"
  fi
  set -C
  if ! true 2>/dev/null >"$target"; then
    die "refusing to overwrite or create: $target"
  fi
  {
    emit_head "${target##*/}" "$purpose"
    if [ -n "$body" ]; then
      cat -- "$body"
    else
      emit_placeholder
    fi
    emit_tail
  } >|"$target"
  chmod +x "$target"
}

main ${1+"$@"}
