#!/bin/sh
# runbook: owner=netperf tested=2026-11-29 modes=check,plan,apply,rollback
# irqpin: move device IRQs off the CPUs the kernel reports as isolated.
# Usage: irqpin.sh check|plan|apply|rollback [--yes] [--max-changes N]
#   check     read only; exit 0 if no IRQ may run on an isolated CPU, 1 if some may
#   plan      read only; print what apply would write; exit 0 once preconditions hold
#   apply     write the plan; needs --yes; journals old values first; verifies after
#   rollback  restore the values the journal recorded before the first change
# Exit status: 0 ok, 1 drift (check), 2 usage, 3 precondition, 4 write or verify
# failure, 5 blast radius exceeded, 6 lock held or stale, 143 TERM, 130 INT, 129 HUP.
# The last line on stdout, unless a signal cut the run short: RESULT mode=M drift=N changed=N status=S
# Roots are overridable so a test can point them at fixtures:
#   RB_SYS (default /sys), RB_PROC (default /proc), RB_STATE (default /var/tmp/irqpin).
set -u
LC_ALL=C
export LC_ALL
unset IFS

# Native zsh aborts on an unmatched glob; these scans allow an empty input set.
case ${ZSH_VERSION-} in
  '') ;;
  *) setopt NO_NOMATCH ;;
esac

RB_SYS=${RB_SYS:-/sys}
RB_PROC=${RB_PROC:-/proc}
RB_STATE=${RB_STATE:-/var/tmp/irqpin}
case $0 in
  */*) here=${0%/*} ;;
  *) here=. ;;
esac
CPULIST=$here/cpulist.sh

mode=${1-}
drift=0
changed=0
locked=0

# shellcheck disable=SC2329 # invoked by the EXIT trap
cleanup() {
  if [ "$locked" -eq 1 ]; then
    rm -f "$RB_STATE/lock/pid"
    rmdir "$RB_STATE/lock"
    locked=0
  fi
  # Preserve the incoming status explicitly, including after a signal trap in mksh.
  exit "$1"
}
trap 'cleanup "$?"' EXIT
trap 'echo "irqpin: interrupted by TERM"; exit 143' TERM
trap 'echo "irqpin: interrupted by INT"; exit 130' INT
trap 'echo "irqpin: interrupted by HUP"; exit 129' HUP

err() {
  printf 'irqpin: %s\n' "$*" >&2
}

# finish CODE STATUS: print the machine-readable last line and exit; the EXIT trap releases the lock.
finish() {
  printf 'RESULT mode=%s drift=%s changed=%s status=%s\n' "${mode:-none}" "$drift" "$changed" "$2"
  exit "$1"
}

usage() {
  err 'usage: irqpin.sh check|plan|apply|rollback [--yes] [--max-changes N]'
  finish 2 usage
}

yes=0
max=8
if [ "$#" -gt 0 ]; then shift; fi
while [ "$#" -gt 0 ]; do
  case $1 in
    --yes) yes=1 ;;
    --max-changes)
      [ "$#" -ge 2 ] || usage
      max=$2
      shift
      ;;
    *) usage ;;
  esac
  shift
done
case $max in
  '' | *[!0-9]*) usage ;;
  *) ;;
esac
case $mode in
  check | plan | apply | rollback) ;;
  *) usage ;;
esac

acquire() {
  mkdir -p "$RB_STATE" || {
    err "cannot create $RB_STATE"
    finish 4 state-dir
  }
  if mkdir "$RB_STATE/lock" 2>/dev/null; then
    locked=1
    printf '%s\n' "$$" >"$RB_STATE/lock/pid"
    return 0
  fi
  holder=$(cat "$RB_STATE/lock/pid" 2>/dev/null) || holder=
  if [ -n "$holder" ] && kill -0 "$holder" 2>/dev/null; then
    err "lock held by pid $holder"
    finish 6 lock-held
  fi
  err "stale lock (holder ${holder:-unknown} is gone); inspect it, then rmdir $RB_STATE/lock"
  finish 6 lock-stale
}

# write_irq IRQ LIST: write one affinity list and read it back into got.
write_irq() {
  printf '%s\n' "$2" >"$RB_PROC/irq/$1/smp_affinity_list" || return 1
  got=$(cat "$RB_PROC/irq/$1/smp_affinity_list") || return 1
}

do_rollback() {
  if [ ! -f "$RB_STATE/undo" ]; then
    echo "nothing to roll back"
    finish 0 nothing-to-roll-back
  fi
  # The first line per IRQ holds the value from before the first change.
  # shellcheck disable=SC2016 # an awk program, not shell
  firsts=$(${CPULIST_AWK:-awk} '!seen[$1]++' "$RB_STATE/undo") || finish 4 journal-read
  while read -r irq old new; do
    [ -n "$irq" ] || continue
    write_irq "$irq" "$old" || {
      err "cannot restore irq $irq"
      finish 4 rollback-failed
    }
    [ "$got" = "$old" ] || {
      err "irq $irq reads $got after restore, wanted $old"
      finish 4 verify-failed
    }
    echo "rollback: irq $irq $new -> $old"
    changed=$((changed + 1))
  done <<EOF
$firsts
EOF
  mv "$RB_STATE/undo" "$RB_STATE/undo.done" || finish 4 journal-archive
  finish 0 rolled-back
}

case $mode in
  apply | rollback) acquire ;;
  *) ;;
esac
if [ "$mode" = rollback ]; then do_rollback; fi

# Observe: read only. Everything below is shared by check, plan and apply.
iso=$(cat "$RB_SYS/devices/system/cpu/isolated" 2>/dev/null) || {
  err "cannot read $RB_SYS/devices/system/cpu/isolated"
  finish 3 no-isolated-file
}
online=$(cat "$RB_SYS/devices/system/cpu/online" 2>/dev/null) || {
  err "cannot read $RB_SYS/devices/system/cpu/online"
  finish 3 no-online-file
}
iso=$("$CPULIST" norm "$iso") || finish 3 bad-isolated-list
online=$("$CPULIST" norm "$online") || finish 3 bad-online-list
if [ -z "$iso" ]; then
  err "no CPU is isolated; refusing to guess a target"
  finish 3 nothing-isolated
fi
house=$("$CPULIST" sub "$online" "$iso") || finish 3 bad-list
if [ -z "$house" ]; then
  err "every online CPU is isolated; there is no housekeeping CPU to move IRQs to"
  finish 3 no-housekeeping
fi
echo "isolated=$iso housekeeping=$house"

plan=
total=0
for d in "$RB_PROC"/irq/[0-9]*; do
  [ -f "$d/smp_affinity_list" ] || continue
  irq=${d##*/}
  aff=$(cat "$d/smp_affinity_list") || continue
  total=$((total + 1))
  hit=$("$CPULIST" and "$aff" "$iso") || continue
  [ -n "$hit" ] || continue
  new=$("$CPULIST" sub "$aff" "$iso") || continue
  [ -n "$new" ] || new=$house
  plan="$plan$irq $aff $new
"
  drift=$((drift + 1))
  echo "irq $irq: $aff -> $new"
done
echo "irqs=$total"

case $mode in
  check)
    if [ "$drift" -gt 0 ]; then finish 1 drift; fi
    finish 0 clean
    ;;
  plan)
    finish 0 planned
    ;;
  *) ;;
esac

# Act: apply only.
if [ "$drift" -eq 0 ]; then
  echo "nothing to do"
  finish 0 nothing-to-do
fi
if [ "$yes" -ne 1 ]; then
  err "apply changes $drift IRQ(s); rerun with --yes after reading the plan"
  finish 2 needs-yes
fi
if [ "$drift" -gt "$max" ]; then
  err "plan changes $drift IRQ(s), more than --max-changes $max; nothing was written"
  finish 5 too-many-changes
fi
while read -r irq old new; do
  [ -n "$irq" ] || continue
  # Write-ahead journal: the undo record exists before the change does.
  printf '%s %s %s\n' "$irq" "$old" "$new" >>"$RB_STATE/undo" || finish 4 journal-write
  write_irq "$irq" "$new" || {
    err "cannot write irq $irq"
    finish 4 write-failed
  }
  logger -t irqpin "irq $irq $old -> $new" 2>/dev/null || :
  got=$(cat "$RB_PROC/irq/$irq/smp_affinity_list") || got=
  if [ "$got" != "$new" ]; then
    err "irq $irq reads '$got' after the write, wanted '$new'"
    finish 4 verify-failed
  fi
  echo "applied irq $irq"
  changed=$((changed + 1))
done <<EOF
$plan
EOF
finish 0 applied
