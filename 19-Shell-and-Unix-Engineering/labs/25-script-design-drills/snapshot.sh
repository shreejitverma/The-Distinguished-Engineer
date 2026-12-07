#!/bin/sh
# snapshot.sh: publish a copy of SRC as an immutable release under DEST and point DEST/current at it.
#
# One reference answer to the classic "design a safe deploy script" prompt. The design choices:
#   - one operator contract: options by getopts, usage errors exit 64, diagnostics on stderr,
#     results on stdout, and a distinct status per failure class (see Exit status);
#   - one writer at a time: a mkdir lock that cleanup removes only when this process created it;
#   - nothing partial is ever visible: copy into a staging directory on the same file system,
#     rename it to releases/ID (so a release that exists is complete), then flip the link;
#   - rerunning with the same ID converges, from any crash point, to the same tree;
#   - -n prints the plan and touches nothing, including the lock;
#   - SIGHUP and SIGTERM clean up and then die by the same signal; SIGKILL cannot be cleaned up,
#     so the next run sweeps what a killed run left behind (but never breaks a lock for you).
#
# Exit status: 0 published, already current, or dry run; 64 usage error; 66 SRC or DEST missing;
# 73 cannot create something under DEST (lock, staging directory, link); 74 copy or rename failed;
# 75 another run holds the lock; 128+N when killed by signal N.
# Test hook: SNAPSHOT_AT=POINT SNAPSHOT_SIG=SIG sends SIG (default TERM) to this shell at POINT
# (locked, staged, copied, released, flipped).
# Usage: snapshot.sh [-n] [-k KEEP] [-i ID] SRC DEST
# Output: "copied releases/ID", "have releases/ID", "current -> releases/ID", "pruned releases/OLD",
# "ok releases/ID is current"; with -n the verbs become "would copy", "would link", "would prune".

# A script written for sh must not run with zsh's native word-splitting and glob rules.
if [ -n "${ZSH_VERSION-}" ]; then
  emulate -R sh
fi

set -u
LC_ALL=C
export LC_ALL

prog=snapshot
dry=0
keep=3
id=
stage=
newlink=
lockdir=
have_lock=0

log() {
  printf '%s: %s\n' "$prog" "$*" >&2
}

# die STATUS MESSAGE...: report on stderr and leave; the EXIT trap runs cleanup.
die() {
  rc=$1
  shift
  log "$*"
  exit "$rc"
}

usage() {
  cat <<'EOF'
Usage: snapshot.sh [-n] [-k KEEP] [-i ID] SRC DEST
Publish a copy of directory SRC as DEST/releases/ID and point DEST/current at it.
  -n       print the plan and change nothing
  -k KEEP  keep at least KEEP releases, at least 1 (default 3)
  -i ID    release name: letters, digits, dot, underscore, hyphen; not starting with a dot
  -h       print this help
EOF
}

usage_error() {
  log "$*"
  usage >&2
  exit 64
}

# point NAME: test hook, see the header.
point() {
  if [ "${SNAPSHOT_AT-}" = "$1" ]; then
    kill -s "${SNAPSHOT_SIG:-TERM}" "$$"
  fi
}

# cleanup: remove only what this process created; idempotent, so it may run twice.
cleanup() {
  if [ -n "$stage" ] && [ -d "$stage" ]; then
    rm -rf -- "$stage"
  fi
  stage=
  if [ -n "$newlink" ]; then
    rm -f -- "$newlink"
  fi
  newlink=
  if [ "$have_lock" -eq 1 ]; then
    rm -rf -- "$lockdir"
  fi
  have_lock=0
}

# fatal SIGNAL STATUS: clean up, restore the default action, and die by the same signal so that
# the caller sees a death by signal, not an exit status that merely looks like one. The exit with
# 128 + N is the fallback when self-kill does not terminate immediately (PID 1, or top-level zsh;
# when zsh unwinds a function on HUP, its restored zhandler intercepts SIGHUP and exits 1).
fatal() {
  cleanup
  trap - EXIT
  trap - "$1"
  kill -s "$1" "$$"
  exit "$2"
}

trap cleanup EXIT
trap 'fatal HUP 129' HUP
trap 'fatal TERM 143' TERM

while getopts ':hnk:i:' opt; do
  case $opt in
    h)
      usage
      exit 0
      ;;
    n) dry=1 ;;
    k) keep=$OPTARG ;;
    i) id=$OPTARG ;;
    :) usage_error "option -$OPTARG needs an argument" ;;
    '?')
      # posh 0.14.1 returns '?' instead of ':' when an option in ":hnk:i:" lacks its argument.
      case ${OPTARG-} in
        k | i) usage_error "option -$OPTARG needs an argument" ;;
        *) usage_error "unknown option -${OPTARG-?}" ;;
      esac
      ;;
    *) usage_error "unhandled getopts result $opt" ;;
  esac
done
shift $((OPTIND - 1))

[ "$#" -eq 2 ] || usage_error "expected SRC and DEST, got $# operands"
src=$1
dest=$2
[ -n "$src" ] && [ -n "$dest" ] || usage_error "SRC and DEST must not be empty"
case $keep in
  '' | *[!0-9]*) usage_error "KEEP must be a positive integer: $keep" ;;
  *) ;;
esac
[ "$keep" -ge 1 ] || usage_error "KEEP must be at least 1: $keep"
if [ -z "$id" ]; then
  id=$(date -u +%Y%m%dT%H%M%SZ) || die 73 "cannot read the clock"
fi
case $id in
  '' | .* | *[!A-Za-z0-9._-]*) usage_error "bad release id: $id" ;;
  *) ;;
esac

[ -d "$src" ] || die 66 "source is not a directory: $src"
[ -d "$dest" ] || die 66 "destination is not a directory: $dest"

rel=$dest/releases/$id
if [ "$dry" -eq 1 ]; then
  verb_copy="would copy"
  verb_link="would link"
  verb_prune="would prune"
else
  verb_copy=copied
  verb_link=
  verb_prune=pruned
fi

# current_id: the release name DEST/current points at, or nothing.
current_id() {
  target=$(readlink "$dest/current" 2>/dev/null) || target=
  case $target in
    releases/*) printf '%s\n' "${target#releases/}" ;;
    *) ;;
  esac
}

# acquire_lock: mkdir is the one atomic test-and-create; its failure has two causes.
acquire_lock() {
  lockdir=$dest/.lock
  if mkdir "$lockdir" 2>/dev/null; then
    have_lock=1
    printf '%s\n' "$$" >"$lockdir/pid" || die 73 "cannot record pid in $lockdir"
    return 0
  fi
  if [ -d "$lockdir" ]; then
    holder=
    if [ -r "$lockdir/pid" ]; then
      read -r holder <"$lockdir/pid" || holder=
    fi
    die 75 "locked by pid ${holder:-unknown}: $lockdir (remove it only after checking that pid)"
  fi
  die 73 "cannot create lock $lockdir"
}

# sweep: under the lock nobody else is staging, so anything left over is from a killed run.
sweep() {
  for old in "$dest"/.stage.* "$dest"/.current.*; do
    if [ -e "$old" ] || [ -L "$old" ]; then
      rm -rf -- "${old:?}"
    fi
  done
}

# flip: rename a fresh link over DEST/current; the name is never absent.
# mv would move the link INTO the directory current resolves to, so it needs -T (GNU, BusyBox)
# or -h (BSD, macOS); neither exists in POSIX.
flip() {
  newlink=$dest/.current.$$
  ln -s -- "releases/$id" "$newlink" || die 73 "cannot create link $newlink"
  if [ ! -L "$dest/current" ] && [ ! -e "$dest/current" ]; then
    mv -f -- "$newlink" "$dest/current" || die 74 "cannot publish current"
  elif mv -f -T -- "$newlink" "$dest/current" 2>/dev/null; then
    :
  elif mv -f -h -- "$newlink" "$dest/current" 2>/dev/null; then
    :
  else
    die 74 "this mv cannot replace a link to a directory atomically (no -T or -h)"
  fi
  newlink=
}

# prune: keep at least KEEP releases (counting ID, even in a dry run), oldest names first,
# and never remove ID or the release current names.
prune() {
  total=0
  for d in "$dest"/releases/*; do
    if [ -d "$d" ] && [ ! -L "$d" ]; then
      total=$((total + 1))
    fi
  done
  if [ ! -d "$rel" ]; then
    total=$((total + 1))
  fi
  excess=$((total - keep))
  # after the flip current names ID; a dry run has not flipped yet, so name it here
  if [ "$dry" -eq 1 ]; then
    cur=$id
  else
    cur=$(current_id)
  fi
  for d in "$dest"/releases/*; do
    [ "$excess" -gt 0 ] || break
    if [ -d "$d" ] && [ ! -L "$d" ]; then
      name=${d##*/}
      if [ "$name" != "$id" ] && [ "$name" != "$cur" ]; then
        if [ "$dry" -eq 0 ]; then
          rm -rf -- "${d:?}"
        fi
        printf '%s releases/%s\n' "$verb_prune" "$name"
        excess=$((excess - 1))
      fi
    fi
  done
}

if [ "$dry" -eq 1 ]; then
  if [ -d "$rel" ]; then
    printf 'have releases/%s\n' "$id"
  else
    printf '%s releases/%s\n' "$verb_copy" "$id"
  fi
  cur=$(current_id)
  if [ "$cur" = "$id" ]; then
    printf 'ok releases/%s is current\n' "$id"
  else
    printf '%s current -> releases/%s\n' "$verb_link" "$id"
    prune
  fi
  exit 0
fi

acquire_lock
point locked
sweep
mkdir -p -- "$dest/releases" || die 73 "cannot create $dest/releases"

cur=$(current_id)
if [ "$cur" = "$id" ] && [ -d "$rel" ]; then
  printf 'ok releases/%s is current\n' "$id"
  exit 0
fi

if [ -d "$rel" ]; then
  # A release is only ever created by renaming a finished staging directory, so it is complete.
  printf 'have releases/%s\n' "$id"
else
  stage=$(mktemp -d "$dest/.stage.XXXXXX") || die 73 "cannot create a staging directory in $dest"
  point staged
  cp -R -- "$src/." "$stage/" || die 74 "copy failed: $src"
  chmod -- 755 "$stage" || die 74 "cannot set the mode of $stage"
  point copied
  mv -- "$stage" "$rel" || die 74 "cannot publish $rel"
  stage=
  printf '%s releases/%s\n' "$verb_copy" "$id"
fi
point released
flip
printf 'current -> releases/%s\n' "$id"
point flipped
prune
