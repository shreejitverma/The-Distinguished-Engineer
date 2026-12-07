#!/bin/sh
# strace-preflight: predict from /proc alone whether `strace` can trace, before you try.
# Usage: strace-preflight.sh [PID]
#   no PID: can strace run a new command here (strace present, Yama scope below 2, or 2 with CAP_SYS_PTRACE)?
#   PID:    can strace attach to that process (-p PID)?
# Environment: PROC_ROOT (default /proc) and STRACE_BIN (default strace) exist so the checks run on
# a fabricated /proc tree and a stub binary.
# Output: key=value lines ending in verdict=...; reason=... follows a blocked verdict.
# Exit status: 0 ok, 1 blocked, 2 usage error, 127 strace not found.
# The order mirrors strace's own attach diagnosis (strace.c diagnose_attach_eperm and hint_yama):
# existing tracer, other owner, then Yama scope, with CAP_SYS_PTRACE (CapEff bit 19) as the override.
proc=${PROC_ROOT:-/proc}
bin=${STRACE_BIN:-strace}
pid=${1-}

# field FILE KEY: print the value after "KEY:" on its line, leading blanks removed.
field() {
  _f=$1
  _k=$2
  [ -r "$_f" ] || return 1
  while IFS= read -r _l || [ -n "$_l" ]; do
    case $_l in
      "$_k":*)
        _v=${_l#"$_k":}
        # Strip leading blanks one at a time: posh has no [:space:] class in patterns.
        while :; do
          case $_v in
            ' '* | '	'*) _v=${_v#?} ;;
            *) break ;;
          esac
        done
        printf '%s\n' "$_v"
        return 0
        ;;
      *) ;;
    esac
  done <"$_f"
  return 1
}

# has_cap_sys_ptrace: succeed when the caller's CapEff has bit 19 (CAP_SYS_PTRACE).
# Bit 19 is the top bit of the fifth hex digit from the right, so no arithmetic is needed.
has_cap_sys_ptrace() {
  _h=$(field "$proc/self/status" CapEff) || return 1
  _h=0000$_h
  _pre=${_h%????}
  _d=${_pre#"${_pre%?}"}
  case $_d in
    [89abcdefABCDEF]) return 0 ;;
    *) return 1 ;;
  esac
}

blocked() {
  printf 'verdict=%s\nreason=%s\n' "$1" "$2"
  exit 1
}

case $pid in
  "" | *[!0-9]*)
    if [ -n "$pid" ]; then
      printf 'usage: strace-preflight.sh [PID]\n' >&2
      exit 2
    fi
    ;;
  *) ;;
esac

if ! strace_path=$(command -v "$bin" 2>/dev/null); then
  printf 'strace=missing\nverdict=no-strace\n'
  exit 127
fi
printf 'strace=%s\n' "$strace_path"

yama=absent
if [ -r "$proc/sys/kernel/yama/ptrace_scope" ]; then
  IFS= read -r yama <"$proc/sys/kernel/yama/ptrace_scope" || yama=absent
fi
case $yama in
  absent | [0-3]) ;;
  *) yama=unknown ;;
esac
printf 'yama=%s\n' "$yama"

if has_cap_sys_ptrace; then
  cap=yes
else
  cap=no
fi
printf 'cap_sys_ptrace=%s\n' "$cap"

if [ -z "$pid" ]; then
  if [ "$yama" = 3 ]; then
    blocked blocked-yama 'ptrace_scope 3 forbids every attach and TRACEME and cannot be changed until reboot'
  fi
  # Scope 2 (admin-only) also refuses a tracer without CAP_SYS_PTRACE for a child that calls
  # PTRACE_TRACEME (ptrace(2), Yama.rst), so even `strace CMD` fails there.
  if [ "$yama" = 2 ] && [ "$cap" = no ]; then
    blocked blocked-yama 'ptrace_scope 2 is admin-only: tracing even a new child needs CAP_SYS_PTRACE'
  fi
  printf 'verdict=ok\n'
  exit 0
fi

statusfile=$proc/$pid/status
if [ ! -r "$statusfile" ]; then
  blocked no-such-process "cannot read $statusfile"
fi
state=$(field "$statusfile" State) || state='?'
tracer=$(field "$statusfile" TracerPid) || tracer=0
uidline=$(field "$statusfile" Uid) || uidline=
tuid=${uidline%%[!0-9]*}
printf 'state=%s\ntracer=%s\ntarget_uid=%s\n' "${state%"${state#?}"}" "$tracer" "$tuid"

case $state in
  Z*) blocked zombie 'a zombie has no user context to trace' ;;
  *) ;;
esac
if [ "$tracer" != 0 ]; then
  blocked already-traced "a process has at most one tracer and pid $tracer holds it"
fi
if [ "$yama" = 3 ]; then
  blocked blocked-yama 'ptrace_scope 3 forbids every attach and cannot be changed until reboot'
fi
case $state in
  D*) printf 'warn=uninterruptible-sleep: the attach stop cannot be taken until the call returns\n' ;;
  *) ;;
esac
if [ "$cap" = yes ]; then
  printf 'verdict=ok\n'
  exit 0
fi
me=$(id -u)
if [ "$tuid" != "$me" ]; then
  blocked other-user "target uid $tuid differs from caller uid $me and CAP_SYS_PTRACE is missing"
fi
case $yama in
  1) blocked blocked-yama "ptrace_scope $yama needs CAP_SYS_PTRACE for a process that is not a descendant (or a target that called prctl PR_SET_PTRACER)" ;;
  2) blocked blocked-yama 'ptrace_scope 2 is admin-only: every attach needs CAP_SYS_PTRACE' ;;
  *) ;;
esac
printf 'verdict=ok\n'
exit 0
