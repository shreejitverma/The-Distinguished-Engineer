#!/bin/sh
# rc.sh RCROOT RUNLEVEL [PREVLEVEL]
#
# Simplified excerpt of the sequential ("none") branch of Debian's /etc/init.d/rc
# (sysvinit 3.18-2, debian/src/sysv-rc/rc), with the hard-coded /etc replaced by RCROOT
# and the stty, init-functions and startpar parts removed.
# Kill links first (only when there is a previous runlevel), then the start links, each
# group being the links that share one order number; the exit status is always 0.

# Native zsh neither splits unquoted expansions nor tolerates an unmatched glob; sh mode fixes both.
if [ -n "${ZSH_VERSION-}" ]; then
  emulate -R sh
fi

rcroot=${1-}
runlevel=${2-}
previous=${3:-${PREVLEVEL:-N}}
if [ -z "$rcroot" ] || [ -z "$runlevel" ]; then
  echo "Usage: $0 RCROOT RUNLEVEL [PREVLEVEL]" >&2
  exit 1
fi

dir=$rcroot/rc$runlevel.d
[ -d "$dir" ] || exit 0

case $runlevel in
  0 | 6) action=stop ;;
  *) action=start ;;
esac

# run_links PREFIX ACTION: run every PREFIX link of the runlevel, one order number at a time.
run_links() {
  prefix=$1
  act=$2
  curlevel=
  for s in "$dir/$prefix"*; do
    level=${s#"$dir/$prefix"}
    level=${level%%[a-zA-Z]*}
    if [ "$level" = "$curlevel" ]; then
      continue
    fi
    curlevel=$level
    for i in "$dir/$prefix$level"*; do
      [ -f "$i" ] || continue
      "$i" "$act"
    done
  done
}

if [ "$previous" != N ]; then
  run_links K stop
fi
run_links S "$action"
exit 0
