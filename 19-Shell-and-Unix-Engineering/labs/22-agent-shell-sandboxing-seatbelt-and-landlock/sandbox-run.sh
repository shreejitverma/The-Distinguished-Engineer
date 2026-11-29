#!/bin/sh
# sandbox-run.sh: run a command with reads allowed everywhere, writes only under --rw
# directories, and loopback/outbound network denied, using the kernel mechanism of the host:
# Seatbelt (/usr/bin/sandbox-exec) on Darwin, Landlock (landlock_exec) on Linux.
#
#   sandbox-run.sh [--rw DIR]... [--net] [--print-plan] -- CMD [ARG...]
#
# Fail closed: if the policy cannot be applied, CMD does not run and the status is nonzero.
#   64 usage, 66 --rw is not a directory, 71 mechanism missing, 78 policy not enforceable here.
# Environment: LANDLOCK_EXEC names the Linux helper (default: landlock_exec next to this script).

die() {
  printf 'sandbox-run: %s\n' "$2" >&2
  exit "$1"
}

# canon DIR: print the physical path of DIR; the trailing-newline sentinel keeps odd names intact.
canon() {
  case $1 in
    /*) canon_p=$1 ;;
    *) canon_p=./$1 ;;
  esac
  canon_d=$(cd "$canon_p" 2>/dev/null && pwd -P && printf x) || return 1
  canon_d=${canon_d%x}
  printf '%s\n' "${canon_d%?}"
}

rw_count=0
want_net=0
print_plan=0
while [ "$#" -gt 0 ]; do
  case $1 in
    --rw)
      [ "$#" -ge 2 ] || die 64 "--rw needs a directory"
      rw_dir=$(canon "$2") || die 66 "not a directory: $2"
      eval "rw_$rw_count=\$rw_dir"
      rw_count=$((rw_count + 1))
      shift 2
      ;;
    --net)
      want_net=1
      shift
      ;;
    --print-plan)
      print_plan=1
      shift
      ;;
    --)
      shift
      break
      ;;
    *) die 64 "unknown option: $1" ;;
  esac
done
[ "$#" -gt 0 ] || die 64 "usage: sandbox-run.sh [--rw DIR]... [--net] [--print-plan] -- CMD [ARG...]"

os=$(uname -s)
case $os in
  Darwin)
    mech=/usr/bin/sandbox-exec
    [ -x "$mech" ] || die 71 "$mech is missing"
    # Paths never enter the profile text: each --rw directory is a named parameter (-D RWn=dir).
    profile='(version 1)
(deny default)
(allow process-exec*)
(allow process-fork)
(allow signal (target same-sandbox))
(allow sysctl-read)
(allow mach-lookup)
(allow file-read*)
(allow file-write* (literal "/dev/null"))'
    i=0
    while [ "$i" -lt "$rw_count" ]; do
      profile="$profile
(allow file-write* (subpath (param \"RW$i\")))"
      i=$((i + 1))
    done
    if [ "$want_net" -eq 1 ]; then
      profile="$profile
(allow network*)"
    fi
    set -- -- "$@"
    i=$rw_count
    while [ "$i" -gt 0 ]; do
      i=$((i - 1))
      eval "rw_dir=\$rw_$i"
      set -- -D "RW$i=$rw_dir" "$@"
    done
    set -- "$mech" -p "$profile" "$@"
    ;;
  Linux)
    mech=${LANDLOCK_EXEC:-$(dirname -- "$0")/landlock_exec}
    [ -x "$mech" ] || die 71 "$mech is missing"
    set -- -- "$@"
    if [ "$want_net" -eq 0 ]; then
      set -- --no-bind-tcp --no-connect-tcp "$@"
    fi
    i=$rw_count
    while [ "$i" -gt 0 ]; do
      i=$((i - 1))
      eval "rw_dir=\$rw_$i"
      set -- -w "$rw_dir" "$@"
    done
    set -- "$mech" -r / -d /dev/null "$@"
    ;;
  *) die 78 "no sandbox mechanism for $os" ;;
esac

if [ "$print_plan" -eq 1 ]; then
  for plan_arg in "$@"; do
    printf '%s\n' "$plan_arg"
  done
  exit 0
fi
exec "$@"
