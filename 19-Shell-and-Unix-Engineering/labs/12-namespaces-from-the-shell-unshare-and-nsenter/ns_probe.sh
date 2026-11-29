#!/bin/sh
# ns_probe: drive unshare(1) and nsenter(1) and print what the kernel reports.
# Usage: ns_probe.sh MODE
# Modes: procns, link, sameparent, gate, idmap, unmapped, uts, pid-self-fork, pid-self-nofork,
#        pid-kids-fork, pid-kids-nofork, persist, target, mountprop, privilege
# Every mode prints "unsupported: <os>" and exits 0 on a kernel that is not Linux.
# Scratch files go under ${TMPDIR:-/tmp} and are removed on exit; the path must be absolute,
# because mountprop matches it against the mount points in /proc/self/mountinfo.
here=${0%/*}
os=$(uname -s)
if [ "$os" != Linux ]; then
  printf 'unsupported: %s\n' "$os"
  exit 0
fi
scratch=$(mktemp -d "${TMPDIR:-/tmp}/nsprobe.XXXXXX") || exit 1
scratch=$(cd "$scratch" && pwd -P) || exit 1
trap 'rm -rf "$scratch"' EXIT

# try NAME CMD...: run CMD; print "NAME=ok", or "NAME=blocked:" plus the first line of its stderr.
try() {
  name=$1
  shift
  if out=$("$@" 2>&1 </dev/null); then
    printf '%s=ok\n' "$name"
  else
    first=$(printf '%s\n' "$out" | sed -n '1p')
    printf '%s=blocked:%s\n' "$name" "$first"
  fi
}

inner="$here/ns_inner.sh"
case ${1-} in
  procns)
    for p in /proc/self/ns/*; do
      printf '%s\n' "${p##*/}"
    done | sort | tr '\n' ' ' | sed 's/ $//'
    echo
    ;;
  link)
    readlink /proc/self/ns/uts
    ;;
  sameparent)
    same=same
    for p in /proc/self/ns/*; do
      n=${p##*/}
      mine=$(readlink "$p")
      theirs=$(sh -c 'readlink "/proc/self/ns/$1"' sh "$n")
      [ "$mine" = "$theirs" ] || same="differs:$n"
    done
    echo "$same"
    ;;
  gate)
    mkdir "$scratch/g"
    try userns unshare --user true
    try rootmap unshare --user --map-root-user true
    try uts unshare --user --map-root-user --uts hostname lab-gate
    try mount unshare --user --map-root-user --mount mount -t tmpfs none "$scratch/g"
    try pid unshare --user --map-root-user --pid --fork true
    ;;
  idmap)
    unshare --user --map-root-user sh "$inner" idmap
    ;;
  unmapped)
    unshare --user sh "$inner" unmapped
    overflow=$(cat /proc/sys/kernel/overflowuid)
    printf 'overflowuid=%s\n' "$overflow"
    ;;
  uts)
    before=$(uname -n)
    printf 'before=%s\n' "$before"
    unshare --user --map-root-user --uts sh "$inner" uts
    after=$(uname -n)
    printf 'after=%s\n' "$after"
    ;;
  pid-self-fork)
    unshare --user --map-root-user --pid --fork sh "$inner" pid-self
    ;;
  pid-self-nofork)
    unshare --user --map-root-user --pid sh "$inner" pid-self
    ;;
  pid-kids-fork)
    unshare --user --map-root-user --pid --fork sh "$inner" pid-kids 2>/dev/null
    ;;
  pid-kids-nofork)
    unshare --user --map-root-user --pid sh "$inner" pid-kids 2>/dev/null
    ;;
  persist)
    unshare --user --map-root-user --mount sh "$inner" persist "$scratch"
    ;;
  target)
    unshare --user --map-root-user sh "$inner" target
    ;;
  mountprop)
    unshare --user --map-root-user --mount sh "$inner" mountprop "$scratch"
    outside=$(ls "$scratch/m")
    printf 'outside=%s\n' "$outside"
    ;;
  privilege)
    capeff=$(awk '/^CapEff:/ { print $2 }' /proc/self/status)
    printf 'cap_sys_admin=%s\n' "$((0x$capeff >> 21 & 1))"
    try plain-uts unshare --uts true
    ;;
  *)
    echo "usage: ns_probe.sh MODE" >&2
    exit 2
    ;;
esac
