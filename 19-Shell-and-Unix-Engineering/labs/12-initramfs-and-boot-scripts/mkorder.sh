#!/bin/sh
# mkorder.sh SCRIPTDIR [PARAM_CONF]
#
# Build-time half of initramfs-tools' boot script ordering: write SCRIPTDIR/ORDER, a shell
# fragment that runs every valid script in SCRIPTDIR in prerequisite order.
# Simplified excerpt of set_initlist, get_prereq_pairs and cache_run_scripts from
# initramfs-tools hook-functions: the same filters, the same "prereqs" protocol, a topological sort,
# the same two lines per script; the real code also resolves scripts from /etc/initramfs-tools.
#
# A script is used only if its name is made of letters, digits, dot, underscore and hyphen, it is
# not a directory, it is executable, and "sh -n" accepts it.
# Anything else is dropped silently (set VERBOSE=y to see why on stderr).
# Each script is asked for its prerequisites with: SCRIPT prereqs

set -eu

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  echo "usage: mkorder.sh SCRIPTDIR [PARAM_CONF]" >&2
  exit 2
fi

initdir=$1
param=${2:-/conf/param.conf}
verbose=${VERBOSE:-n}
lab_dir=$(dirname "$0")

why() {
  if [ "$verbose" = y ]; then
    echo "$1 ignored: $2" >&2
  fi
}

# One name per line.
# The directory is listed with ls because native zsh aborts on a glob that matches nothing, and
# an unquoted parameter is not split there, so the list is read back with read.
list_scripts() {
  # shellcheck disable=SC2012 # names are filtered by the case below; ls is safe here
  ls -A "$initdir" | while IFS= read -r name; do
    case $name in
      ORDER) continue ;;
      *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]*)
        why "$name" "not alphanumeric, dot, underscore or hyphen"
        continue
        ;;
      *) ;;
    esac
    if [ -d "$initdir/$name" ]; then
      why "$name" "a directory"
      continue
    fi
    if [ ! -x "$initdir/$name" ]; then
      why "$name" "not executable"
      continue
    fi
    if ! sh -n "$initdir/$name"; then
      why "$name" "bad syntax"
      continue
    fi
    echo "$name"
  done
}
initlist=$(list_scripts)

# One "x x" pair per script records its presence; "p x" says p must run before x.
# A prerequisite that names no script still appears in the tsort output and is skipped below.
pairs() {
  printf '%s\n' "$initlist" | while read -r x; do
    [ -n "$x" ] || continue
    echo "$x $x"
    # a command substitution is split in every shell, including native zsh
    for p in $("$initdir/$x" prereqs); do
      echo "$p $x"
    done
  done
}

sort_pairs() {
  if command -v tsort >/dev/null 2>&1; then
    tsort
  else
    awk -f "$lab_dir/order-pairs.awk" || {
      echo "mkorder: cannot order prerequisites" >&2
      return 1
    }
  fi
}

runlist=$(pairs | sort_pairs)

: >"$initdir/ORDER"
printf '%s\n' "$runlist" | while read -r x; do
  [ -n "$x" ] && [ -f "$initdir/$x" ] || continue
  # shellcheck disable=SC2016 # defer the arguments to the shell sourcing ORDER
  printf '%s %s\n' "$initdir/$x" '${1+"$@"}' >>"$initdir/ORDER"
  echo "[ -e $param ] && . $param" >>"$initdir/ORDER"
done
