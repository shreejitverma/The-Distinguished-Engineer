#!/bin/sh
# irqtool.sh - audit isolcpus and IRQ affinity against a procfs and sysfs tree.
#
# Every subcommand reads below a ROOT directory: "/" on a live Linux host, a fixture tree in tests,
# so the same code audits a real machine and a captured one.
# It is a model of the kernel's rules built from reading the sources (see the note), not the kernel.
#
# usage: irqtool.sh expand LIST | mask NCPUS LIST | unmask MASK | minus|inter|union A B
#        irqtool.sh cmdline ROOT | check ROOT | audit ROOT [LIST] | plan ROOT [LIST] | apply ROOT [LIST]
#        irqtool.sh delta BEFORE AFTER LIST
#
# exit status: 0 clean, 1 findings, 2 usage error or unreadable input.

case $0 in
  */*) tool_dir=${0%/*} ;;
  *) tool_dir=. ;;
esac
# shellcheck source=SCRIPTDIR/cpulist.sh
. "$tool_dir/cpulist.sh"

AWK=${AWK:-awk}
ROOT=
RD=
HV=-
CL=
HK_DOMAIN=-
HK_MIRQ=-
HK_NOISE=-
RCU_NOCBS=-
IRQAFF=-
WARNS=0
SAY=1
NCPUS=0
PROT=
PSRC=
ONLINE=

die() {
  printf 'irqtool: %s\n' "$*" >&2
  exit 2
}

usage() {
  printf 'usage: irqtool.sh expand LIST | mask NCPUS LIST | unmask MASK | minus|inter|union A B\n' >&2
  printf '       irqtool.sh cmdline|check ROOT | audit|plan|apply ROOT [LIST] | delta BEFORE AFTER LIST\n' >&2
  exit 2
}

# warn TEXT: count a finding and print it (printing is off while SAY is 0).
warn() {
  WARNS=$((WARNS + 1))
  if [ "$SAY" -eq 1 ]; then
    printf 'warn: %s\n' "$*"
  fi
}

info() {
  if [ "$SAY" -eq 1 ]; then
    printf 'info: %s\n' "$*"
  fi
}

# run_awk ARGS: run the awk named by AWK, which may be the two words "busybox awk".
run_awk() {
  case $AWK in
    "busybox awk") busybox awk "$@" ;;
    *) "$AWK" "$@" ;;
  esac
}

# canon LIST: print LIST canonically; fail when it is malformed.
canon() {
  cpu_op union "$1" ""
}

# read_one FILE: set RD to the first line of FILE; fail when it is unreadable or empty.
read_one() {
  RD=
  [ -r "$1" ] || return 1
  IFS= read -r RD <"$1" || [ -n "$RD" ]
}

# set_root DIR: set ROOT to DIR without a trailing slash, so "/" becomes "" and paths read "/proc/...".
set_root() {
  [ -n "$1" ] || die "missing ROOT"
  [ -d "$1" ] || die "no such directory: $1"
  ROOT=${1%/}
}

# join_set VALUE...: comma-join the values that are not "-".
join_set() {
  js_out=
  for js_v in "$@"; do
    [ "$js_v" = - ] || js_out=${js_out:+$js_out,}$js_v
  done
  printf '%s\n' "$js_out"
}

# get_ncpus: set NCPUS from sysfs "possible" (0 when unreadable).
get_ncpus() {
  NCPUS=0
  if read_one "$ROOT/sys/devices/system/cpu/possible" && cpu_parse "$RD" && [ "$CPU_MAX" -ge 0 ]; then
    NCPUS=$((CPU_MAX + 1))
  fi
}

# hk_get TYPE: set HV to the CPU list recorded for a housekeeping type, or "-".
hk_get() {
  case $1 in
    domain) HV=$HK_DOMAIN ;;
    managed_irq) HV=$HK_MIRQ ;;
    nohz) HV=$HK_NOISE ;;
    *) ;;
  esac
}

hk_put() {
  case $1 in
    domain) HK_DOMAIN=$2 ;;
    managed_irq) HK_MIRQ=$2 ;;
    nohz) HK_NOISE=$2 ;;
    *) ;;
  esac
}

# hk_setup SOURCE LIST TYPE...: simplified model of housekeeping_setup() in kernel/sched/isolation.c.
# A flag that is already set must be given the same CPU list again, otherwise the whole parameter is ignored.
hk_setup() {
  hs_src=$1
  hs_list=$2
  shift 2
  for hs_t in "$@"; do
    hk_get "$hs_t"
    if [ "$HV" != - ] && [ "$HV" != "$hs_list" ]; then
      warn "$hs_src: $hs_t is already $HV, so $hs_list is ignored (the same flag must name the same CPUs)"
      return 0
    fi
  done
  for hs_t in "$@"; do
    hk_put "$hs_t" "$hs_list"
  done
}

# cmdline_list WHAT RAW: set CL to the canonical CPU list of a boot parameter; fail (and say why) when it is unusable.
cmdline_list() {
  CL=
  case $2 in
    *N* | *:*)
      info "$1: CPU list '$2' uses the N or used/group syntax, which this tool does not model"
      return 1
      ;;
    *) ;;
  esac
  if cpu_parse "$2"; then
    CL=$(cpu_fmt)
  fi
  if [ -z "$CL" ]; then
    warn "$1: incorrect CPU range '$2', the parameter is ignored"
    return 1
  fi
}

# parse_isolcpus ARG: model of housekeeping_isolcpus_setup(): flags first, then the CPU list.
parse_isolcpus() {
  pi_s=$1
  pi_nohz=0
  pi_domain=0
  pi_mirq=0
  while :; do
    case $pi_s in
      [A-Za-z]*) ;;
      *) break ;;
    esac
    case $pi_s in
      nohz,*)
        pi_nohz=1
        pi_s=${pi_s#nohz,}
        continue
        ;;
      domain,*)
        pi_domain=1
        pi_s=${pi_s#domain,}
        continue
        ;;
      managed_irq,*)
        pi_mirq=1
        pi_s=${pi_s#managed_irq,}
        continue
        ;;
      *) ;;
    esac
    pi_flag=${pi_s%%,*}
    case $pi_flag in
      *[!A-Za-z_]*)
        warn "isolcpus: invalid flag $pi_flag, the whole parameter is ignored"
        return 1
        ;;
      *) ;;
    esac
    info "isolcpus: skipped unknown flag $pi_flag"
    case $pi_s in
      *,*) pi_s=${pi_s#*,} ;;
      *) pi_s= ;;
    esac
  done
  if [ "$pi_nohz$pi_domain$pi_mirq" = 000 ]; then
    pi_domain=1
  fi
  cmdline_list isolcpus "$pi_s" || return 1
  pi_list=$CL
  set --
  [ "$pi_domain" -eq 0 ] || set -- "$@" domain
  [ "$pi_mirq" -eq 0 ] || set -- "$@" managed_irq
  [ "$pi_nohz" -eq 0 ] || set -- "$@" nohz
  hk_setup isolcpus "$pi_list" "$@"
}

# parse_cmdline: read ROOT/proc/cmdline into HK_*, RCU_NOCBS, and IRQAFF.
parse_cmdline() {
  [ -r "$ROOT/proc/cmdline" ] || die "cannot read $ROOT/proc/cmdline"
  read_one "$ROOT/proc/cmdline" || true
  pc_rest=$RD
  while :; do
    pc_rest=${pc_rest#"${pc_rest%%[! ]*}"}
    [ -n "$pc_rest" ] || break
    pc_tok=${pc_rest%% *}
    pc_rest=${pc_rest#"$pc_tok"}
    case $pc_tok in
      isolcpus=*)
        parse_isolcpus "${pc_tok#isolcpus=}" || true
        ;;
      nohz_full=*)
        if cmdline_list nohz_full "${pc_tok#nohz_full=}"; then
          hk_setup nohz_full "$CL" nohz
        fi
        ;;
      rcu_nocbs=*)
        if cmdline_list rcu_nocbs "${pc_tok#rcu_nocbs=}"; then
          RCU_NOCBS=$CL
        fi
        ;;
      irqaffinity=*)
        if cmdline_list irqaffinity "${pc_tok#irqaffinity=}"; then
          IRQAFF=$CL
        fi
        ;;
      *) ;;
    esac
  done
}

show() {
  if [ "$2" = - ]; then
    printf '%s=none\n' "$1"
  else
    printf '%s=%s\n' "$1" "$2"
  fi
}

cmd_cmdline() {
  [ "$#" -eq 1 ] || usage
  set_root "$1"
  parse_cmdline
  show domain "$HK_DOMAIN"
  show managed_irq "$HK_MIRQ"
  show nohz "$HK_NOISE"
  show rcu_nocbs "$RCU_NOCBS"
  show irqaffinity "$IRQAFF"
}

cmd_check() {
  [ "$#" -eq 1 ] || usage
  set_root "$1"
  parse_cmdline
  ck_raw=$(join_set "$HK_DOMAIN" "$HK_NOISE" "$HK_MIRQ")
  ck_prot=$(canon "$ck_raw")
  if [ -z "$ck_prot" ]; then
    printf 'check: ok (no isolated CPUs on the command line)\n'
    return 0
  fi
  if [ "$IRQAFF" = - ]; then
    warn "irqaffinity= is not set: IRQs allocated after boot default to every CPU, including $ck_prot"
  else
    ck_hit=$(cpu_op inter "$IRQAFF" "$ck_prot")
    [ -z "$ck_hit" ] || warn "irqaffinity=$IRQAFF includes isolated CPUs $ck_hit"
  fi
  ck_dom=$HK_DOMAIN
  [ "$ck_dom" != - ] || ck_dom=
  ck_no=$(cpu_op minus "$ck_prot" "$ck_dom")
  [ -z "$ck_no" ] || warn "CPUs $ck_no have no domain isolation: the scheduler can still balance tasks onto them"
  ck_mi=$HK_MIRQ
  [ "$ck_mi" != - ] || ck_mi=
  ck_no=$(cpu_op minus "$ck_prot" "$ck_mi")
  [ -z "$ck_no" ] || warn "managed_irq does not cover CPUs $ck_no: managed interrupts such as NVMe queues are not steered away from them"
  get_ncpus
  if [ "$NCPUS" -gt 0 ]; then
    ck_rest=$(cpu_op minus "0-$((NCPUS - 1))" "$ck_prot")
    [ -n "$ck_rest" ] || warn "isolated CPUs cover all $NCPUS CPUs: the kernel falls back to the boot CPU for housekeeping"
  fi
  if [ "$WARNS" -eq 0 ]; then
    printf 'check: ok\n'
    return 0
  fi
  printf 'check: %s warning(s)\n' "$WARNS"
  return 1
}

# get_protected [LIST]: set PROT and PSRC, the CPUs that must stay free of IRQs.
get_protected() {
  PROT=
  PSRC=argument
  if [ "$#" -ge 1 ] && [ -n "$1" ]; then
    PROT=$(canon "$1") || die "bad CPU list: $1"
    return 0
  fi
  PSRC=sysfs
  gp_raw=
  gp_seen=0
  for gp_f in isolated nohz_full; do
    if read_one "$ROOT/sys/devices/system/cpu/$gp_f"; then
      gp_seen=1
      [ -z "$RD" ] || gp_raw=${gp_raw:+$gp_raw,}$RD
    fi
  done
  if [ "$gp_seen" -eq 0 ]; then
    PSRC=cmdline
    SAY=0
    parse_cmdline
    SAY=1
    gp_raw=$(join_set "$HK_DOMAIN" "$HK_NOISE")
  fi
  PROT=$(canon "$gp_raw")
}

# irq_label N: the last column of the /proc/interrupts row for IRQ N, or "-".
irq_label() {
  il_name=
  if [ -r "$ROOT/proc/interrupts" ]; then
    il_name=$(run_awk -v k="$1:" '$1 == k { print $NF; exit }' "$ROOT/proc/interrupts")
  fi
  printf '%s\n' "${il_name:--}"
}

# scan MODE [LIST]: classify every IRQ under ROOT/proc/irq. MODE is audit, plan, or apply.
#   OK     the effective CPU is outside the protected set
#   WIDE   writable, and the allowed mask reaches the protected set although the effective CPU does not
#   LEAK   writable, and the effective CPU is protected: fixable from user space
#   STUCK  not writable (managed or no affinity support) and the effective CPU is protected
scan() {
  sc_mode=$1
  shift
  [ -d "$ROOT/proc/irq" ] || die "no proc/irq under ${ROOT:-/}: not a Linux procfs"
  get_protected "$@"
  if [ -z "$PROT" ]; then
    printf '%s root=%s protected=none: no isolated CPUs to audit\n' "$sc_mode" "${ROOT:-/}"
    return 0
  fi
  if [ "$sc_mode" = audit ]; then
    printf 'audit root=%s protected=%s source=%s\n' "${ROOT:-/}" "$PROT" "$PSRC"
  fi
  if read_one "$ROOT/sys/devices/system/cpu/online" || read_one "$ROOT/sys/devices/system/cpu/possible"; then
    ONLINE=$RD
  fi
  get_ncpus
  sc_ok=0
  sc_wide=0
  sc_leak=0
  sc_stuck=0
  sc_irqs=0
  sc_wrote=0
  sc_failed=0
  sc_default=skip
  if read_one "$ROOT/proc/irq/default_smp_affinity" && sc_dlist=$(cpu_unmask "$RD"); then
    sc_dmask=$RD
    sc_dhit=$(cpu_op inter "$sc_dlist" "$PROT")
    if [ -n "$sc_dhit" ]; then
      sc_default=leak
    else
      sc_default=ok
    fi
    if [ "$sc_mode" = audit ]; then
      if [ "$sc_default" = leak ]; then
        printf 'LEAK  default_smp_affinity=%s cpus=%s overlap=%s\n' "$sc_dmask" "$sc_dlist" "$sc_dhit"
      else
        printf 'OK    default_smp_affinity=%s cpus=%s\n' "$sc_dmask" "$sc_dlist"
      fi
    elif [ "$sc_default" = leak ]; then
      sc_dnew=$(cpu_op minus "$sc_dlist" "$PROT")
      [ -n "$sc_dnew" ] || sc_dnew=$(cpu_op minus "$ONLINE" "$PROT")
      if [ "$NCPUS" -eq 0 ] || [ -z "$sc_dnew" ]; then
        printf '# default_smp_affinity=%s overlaps %s but the CPU count or housekeeping set is unknown\n' "$sc_dmask" "$sc_dhit"
      else
        sc_dnew=$(cpu_mask "$NCPUS" "$sc_dnew")
        sc_df=$ROOT/proc/irq/default_smp_affinity
        if [ "$sc_mode" = plan ]; then
          printf 'echo %s > %s\n' "$sc_dnew" "$sc_df"
        elif { printf '%s\n' "$sc_dnew" >"$sc_df"; } 2>/dev/null; then
          sc_wrote=$((sc_wrote + 1))
          printf 'wrote default_smp_affinity=%s\n' "$sc_dnew"
        else
          sc_failed=$((sc_failed + 1))
          printf 'failed default_smp_affinity\n'
        fi
      fi
    fi
  fi
  sc_list=$(
    for sc_p in "$ROOT"/proc/irq/[0-9]*; do
      [ -d "$sc_p" ] && printf '%s\n' "${sc_p##*/}"
    done | sort -n
  )
  while IFS= read -r sc_n; do
    [ -n "$sc_n" ] || continue
    sc_d=$ROOT/proc/irq/$sc_n
    read_one "$sc_d/smp_affinity_list" || continue
    sc_smp=$RD
    if read_one "$sc_d/effective_affinity_list"; then
      sc_eff=$RD
    else
      sc_eff=$sc_smp
    fi
    sc_w=$(find "$sc_d/smp_affinity_list" -perm -200 -print)
    if [ -n "$sc_w" ]; then
      sc_mv=yes
    else
      sc_mv=no
    fi
    sc_hit=$(cpu_op inter "$sc_eff" "$PROT")
    sc_reach=$(cpu_op inter "$sc_smp" "$PROT")
    if [ -n "$sc_hit" ] && [ "$sc_mv" = yes ]; then
      sc_st=LEAK
      sc_leak=$((sc_leak + 1))
    elif [ -n "$sc_hit" ]; then
      sc_st=STUCK
      sc_stuck=$((sc_stuck + 1))
    elif [ -n "$sc_reach" ] && [ "$sc_mv" = yes ]; then
      sc_st=WIDE
      sc_wide=$((sc_wide + 1))
    else
      sc_st=OK
      sc_ok=$((sc_ok + 1))
    fi
    sc_irqs=$((sc_irqs + 1))
    sc_name=$(irq_label "$sc_n")
    if [ "$sc_mode" = audit ]; then
      printf '%-5s irq %s %s smp=%s eff=%s movable=%s\n' "$sc_st" "$sc_n" "$sc_name" "$sc_smp" "$sc_eff" "$sc_mv"
      continue
    fi
    case $sc_st in
      STUCK)
        printf '# STUCK irq %s %s is not writable from user space: use isolcpus=managed_irq or change the device queue count\n' "$sc_n" "$sc_name"
        ;;
      LEAK | WIDE)
        sc_tgt=$(cpu_op minus "$sc_smp" "$PROT")
        [ -n "$sc_tgt" ] || sc_tgt=$(cpu_op minus "$ONLINE" "$PROT")
        if [ -z "$sc_tgt" ]; then
          printf '# irq %s %s has no housekeeping CPU to move to\n' "$sc_n" "$sc_name"
        elif [ "$sc_mode" = plan ]; then
          printf 'echo %s > %s/smp_affinity_list\n' "$sc_tgt" "$sc_d"
        elif [ "$sc_smp" = "$sc_tgt" ]; then
          :
        elif { printf '%s\n' "$sc_tgt" >"$sc_d/smp_affinity_list"; } 2>/dev/null; then
          sc_wrote=$((sc_wrote + 1))
          printf 'wrote irq %s %s smp_affinity_list=%s\n' "$sc_n" "$sc_name" "$sc_tgt"
        else
          sc_failed=$((sc_failed + 1))
          printf 'failed irq %s %s\n' "$sc_n" "$sc_name"
        fi
        ;;
      *) ;;
    esac
  done <<EOF
$sc_list
EOF
  case $sc_mode in
    audit)
      printf 'summary: irqs=%s ok=%s wide=%s leak=%s stuck=%s default=%s\n' "$sc_irqs" "$sc_ok" "$sc_wide" "$sc_leak" "$sc_stuck" "$sc_default"
      [ $((sc_leak + sc_stuck)) -eq 0 ] && [ "$sc_default" != leak ]
      ;;
    plan)
      printf '# plan: protected=%s leak=%s wide=%s stuck=%s\n' "$PROT" "$sc_leak" "$sc_wide" "$sc_stuck"
      ;;
    apply)
      printf 'apply: wrote=%s failed=%s stuck=%s\n' "$sc_wrote" "$sc_failed" "$sc_stuck"
      [ "$sc_failed" -eq 0 ]
      ;;
    *) ;;
  esac
}

cmd_scan() {
  [ "$#" -ge 2 ] || usage
  sc_cmd=$1
  shift
  set_root "$1"
  shift
  scan "$sc_cmd" "$@"
}

# cmd_delta BEFORE AFTER LIST: the /proc/interrupts counts that grew on the listed CPUs between two snapshots.
cmd_delta() {
  [ "$#" -eq 3 ] || usage
  [ -r "$1" ] && [ -r "$2" ] || die "cannot read a snapshot"
  cpu_parse "$3" || die "bad CPU list: $3"
  dl_cpus=$CPU_SET
  dl_list=$(cpu_fmt)
  dl_rows=$(
    run_awk -v cpus="$dl_cpus" '
      FNR == 1 { file++; ncpu = NF; next }
      {
        sum = 0
        n = 0
        i = 2
        while (i <= NF && n < ncpu && $i ~ /^[0-9]+$/) {
          if (index(cpus, " " n " ") > 0) sum += $i
          n++
          i++
        }
        if ($1 ~ /^[0-9]+:$/) {
          label = (i <= NF) ? $NF : "-"
        } else {
          label = ""
          for (j = i; j <= NF; j++) label = label (label == "" ? "" : "_") $j
          if (label == "") label = "-"
        }
        val[file, $1] = sum
        lab[$1] = label
        seen[$1] = 1
      }
      END {
        for (k in seen) {
          if (((1, k) in val) && ((2, k) in val)) {
            d = val[2, k] - val[1, k]
            if (d > 0) printf "%d %s %s\n", d, k, lab[k]
          }
        }
      }' "$1" "$2" | LC_ALL=C sort -k1,1nr -k2,2
  )
  printf 'delta on CPUs %s between snapshots:\n' "$dl_list"
  dl_total=0
  while read -r dl_d dl_k dl_l; do
    [ -n "$dl_d" ] || continue
    printf '%7s %s %s\n' "$dl_d" "$dl_k" "$dl_l"
    dl_total=$((dl_total + dl_d))
  done <<EOF
$dl_rows
EOF
  printf 'total %s\n' "$dl_total"
  [ "$dl_total" -eq 0 ]
}

cmd=${1-}
[ "$#" -eq 0 ] || shift
case $cmd in
  expand)
    [ "$#" -eq 1 ] || usage
    cpu_parse "$1" || die "bad CPU list: $1"
    cpu_fmt
    ;;
  mask)
    [ "$#" -eq 2 ] || usage
    cpu_mask "$1" "$2" || die "bad NCPUS or CPU list: $1 $2"
    ;;
  unmask)
    [ "$#" -eq 1 ] || usage
    cpu_unmask "$1" || die "bad CPU mask: $1"
    ;;
  minus | inter | union)
    [ "$#" -eq 2 ] || usage
    cpu_op "$cmd" "$1" "$2" || die "bad CPU list: $1 or $2"
    ;;
  cmdline) cmd_cmdline "$@" ;;
  check) cmd_check "$@" ;;
  audit | plan | apply) cmd_scan "$cmd" "$@" ;;
  delta) cmd_delta "$@" ;;
  *) usage ;;
esac
