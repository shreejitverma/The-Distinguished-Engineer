#!/bin/sh
# cgtool: a read-side model of the cgroup v2 file formats and of the kernel rules a shell script trips over.
# It never writes to a cgroup file, so it runs unprivileged on any host; the live mode only reads.
#
# Usage: cgtool.sh MODE [ARG...]
#   self-path FILE                 v2 entry of a /proc/PID/cgroup style file
#   flat-get FILE KEY              value of KEY in a flat-keyed file (memory.events, cgroup.stat)
#   nested-get FILE KEY SUBKEY     SUBKEY of the line keyed KEY in a nested-keyed file (io.stat, io.max, cpu.pressure)
#   cpu-max FILE                   decode a cpu.max file into quota, period and cores
#   view REAL NSROOT               the path /proc/PID/cgroup shows inside a cgroup namespace rooted at NSROOT
#   common-ancestor A B            nearest common ancestor of two cgroup paths
#   can-move SRC DST DELEGATED...  would an unprivileged delegatee be allowed to move a process from SRC to DST
#   pid-parse STRING               how the kernel parses a write to cgroup.procs (kstrtoint with base 0)
#   bandwidth QUOTA PERIOD [BURST] the argument checks the kernel applies to a cpu.max write
#   reserved-name NAME             would a cgroup directory called NAME collide with an interface file
#   check-tree DIR                 check a directory tree of cgroup files against the structural rules
#   live                           what this host exposes: cgroup2 mounts and the caller's own cgroup
# Example: cgtool.sh cpu-max cpu.max   ->   quota=150000 period=100000 cores=1.50

# Native zsh does not field split unquoted expansions; this script needs POSIX word splitting.
if [ -n "${ZSH_VERSION-}" ]; then
  emulate -R sh
fi
unset IFS
set -f

LC_ALL=C
export LC_ALL

die() {
  printf 'cgtool: %s\n' "$*" >&2
  exit 2
}

# cg_norm WORDS...: the words sorted, unique and space separated, with no trailing space.
# Each stage runs on its own so its status is not masked; sort -u leaves at most one empty
# line, always first, so trimming one space at each end removes it and the trailing separator.
cg_norm() {
  # shellcheck disable=SC2020 # both blank and tab map to newline on purpose
  cn_text=$(printf '%s\n' "$*" | tr -s ' \t' '\n\n')
  cn_text=$(printf '%s\n' "$cn_text" | sort -u)
  cn_text=$(printf '%s\n' "$cn_text" | tr '\n' ' ')
  cn_text=${cn_text# }
  printf '%s\n' "${cn_text% }"
}

# cg_words FILE: the normalized words of a file, empty when the file does not exist.
cg_words() {
  if [ -r "$1" ]; then
    cw_content=$(cat "$1")
    cg_norm "$cw_content"
  fi
}

# cg_trim PATH: strip one trailing slash, and turn the root into the empty string.
cg_trim() {
  case $1 in
    / | "") printf '\n' ;;
    */) printf '%s\n' "${1%/}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

mode_self_path() {
  [ "$#" -eq 1 ] || die "self-path FILE"
  sp_path=none
  sp_deleted=no
  sp_v1=0
  while IFS= read -r sp_line || [ -n "$sp_line" ]; do
    case $sp_line in
      0::*) sp_path=${sp_line#0::} ;;
      *) sp_v1=$((sp_v1 + 1)) ;;
    esac
  done <"$1"
  case $sp_path in
    *" (deleted)")
      sp_deleted=yes
      sp_path=${sp_path%" (deleted)"}
      ;;
    *) ;;
  esac
  printf 'path=%s deleted=%s v1lines=%s\n' "$sp_path" "$sp_deleted" "$sp_v1"
}

mode_flat_get() {
  [ "$#" -eq 2 ] || die "flat-get FILE KEY"
  while read -r fg_key fg_val _; do
    if [ "$fg_key" = "$2" ]; then
      printf '%s\n' "$fg_val"
      return 0
    fi
  done <"$1"
  printf 'cgtool: no key %s in %s\n' "$2" "$1" >&2
  return 1
}

mode_nested_get() {
  [ "$#" -eq 3 ] || die "nested-get FILE KEY SUBKEY"
  while read -r ng_key ng_rest; do
    [ "$ng_key" = "$2" ] || continue
    # shellcheck disable=SC2086,SC2248 # intentional word splitting of the SUBKEY=VALUE fields
    for ng_kv in $ng_rest; do
      case $ng_kv in
        "$3"=*)
          printf '%s\n' "${ng_kv#*=}"
          return 0
          ;;
        *) ;;
      esac
    done
  done <"$1"
  printf 'cgtool: no %s %s in %s\n' "$2" "$3" "$1" >&2
  return 1
}

mode_cpu_max() {
  [ "$#" -eq 1 ] || die "cpu-max FILE"
  read -r cm_quota cm_period <"$1" || [ -n "$cm_quota" ] || die "empty $1"
  case $cm_period in
    "" | *[!0-9]*) die "bad period in $1" ;;
    *) ;;
  esac
  [ "$cm_period" -gt 0 ] || die "zero period in $1"
  case $cm_quota in
    max) printf 'quota=max period=%s cores=unlimited\n' "$cm_period" ;;
    "" | *[!0-9]*) die "bad quota in $1" ;;
    *)
      cm_hundredths=$((cm_quota * 100 / cm_period))
      printf 'quota=%s period=%s cores=%s.%02d\n' "$cm_quota" "$cm_period" "$((cm_hundredths / 100))" "$((cm_hundredths % 100))"
      ;;
  esac
}

# cg_up PATH_A PATH_B: set CG_ANCESTOR to the deepest ancestor of B (or B itself) that is a prefix of A, and CG_DOTS to one "/.." per level A had to climb.
# The trailing slash in the comparison keeps /a/bc from matching /a/bcd.
cg_up() {
  # a path that does not start with a slash would never match, and the climb below would not end
  case $1 in
    /*) ;;
    *) die "cgroup path must start with a slash: $1" ;;
  esac
  case $2 in
    /*) ;;
    *) die "cgroup path must start with a slash: $2" ;;
  esac
  cg_a=$(cg_trim "$1")
  cg_b=$(cg_trim "$2")
  CG_DOTS=
  while :; do
    case "$cg_b/" in
      "$cg_a"/*) break ;;
      *) ;;
    esac
    cg_a=${cg_a%/*}
    CG_DOTS="$CG_DOTS/.."
  done
  CG_ANCESTOR=$cg_a
  CG_REST=${cg_b#"$cg_a"}
}

mode_view() {
  [ "$#" -eq 2 ] || die "view REAL NSROOT"
  cg_up "$2" "$1"
  cv_out="$CG_DOTS$CG_REST"
  printf '%s\n' "${cv_out:-/}"
}

mode_common_ancestor() {
  [ "$#" -eq 2 ] || die "common-ancestor A B"
  cg_up "$1" "$2"
  printf '%s\n' "${CG_ANCESTOR:-/}"
}

mode_can_move() {
  [ "$#" -ge 3 ] || die "can-move SRC DST DELEGATED..."
  mm_src=$1
  mm_dst=$2
  shift 2
  cg_up "$mm_src" "$mm_dst"
  mm_anc=$CG_ANCESTOR
  for mm_root in "$@"; do
    mm_root=$(cg_trim "$mm_root")
    # the delegatee can write cgroup.procs of the delegated root and everything below it
    case "$mm_anc/" in
      "$mm_root"/*)
        printf 'allowed\n'
        return 0
        ;;
      *) ;;
    esac
  done
  printf 'EACCES\n'
}

mode_pid_parse() {
  [ "$#" -eq 1 ] || die "pid-parse STRING"
  pp_s=$1
  pp_neg=no
  case $pp_s in
    -*)
      # kstrtoll: a minus sign is consumed here, and the rest may not start with a plus sign
      pp_neg=yes
      pp_s=${pp_s#-}
      ;;
    +*) pp_s=${pp_s#+} ;;
    *) ;;
  esac
  # _parse_integer_fixup_radix with base 0: 0x and a hex digit is hex, any other leading 0 is octal
  pp_base=10
  case $pp_s in
    0[xX][0-9a-fA-F]*)
      pp_base=16
      pp_s=${pp_s#??}
      ;;
    0*) pp_base=8 ;;
    *) ;;
  esac
  # Accumulate negatively so INT_MIN fits even in mksh's signed 32-bit arithmetic.
  pp_limit=-2147483647
  [ "$pp_neg" = yes ] && pp_limit=-2147483648
  pp_cutoff=$((pp_limit / pp_base))
  pp_last=$((-(pp_limit % pp_base)))
  pp_n=0
  pp_digits=0
  pp_big=no
  while [ -n "$pp_s" ]; do
    pp_rest=${pp_s#?}
    pp_c=${pp_s%"$pp_rest"}
    case $pp_c in
      [0-9]) pp_d=$pp_c ;;
      a | A) pp_d=10 ;;
      b | B) pp_d=11 ;;
      c | C) pp_d=12 ;;
      d | D) pp_d=13 ;;
      e | E) pp_d=14 ;;
      f | F) pp_d=15 ;;
      *) break ;;
    esac
    [ "$pp_d" -lt "$pp_base" ] || break
    pp_digits=$((pp_digits + 1))
    if [ "$pp_big" = no ]; then
      if [ "$pp_n" -lt "$pp_cutoff" ] || { [ "$pp_n" -eq "$pp_cutoff" ] && [ "$pp_d" -gt "$pp_last" ]; }; then
        pp_big=yes
      else
        pp_n=$((pp_n * pp_base - pp_d))
      fi
    fi
    pp_s=$pp_rest
  done
  if [ "$pp_digits" -eq 0 ] || [ -n "$pp_s" ]; then
    printf 'EINVAL\n'
    return 0
  fi
  if [ "$pp_big" = yes ]; then
    printf 'ERANGE\n'
    return 0
  fi
  if [ "$pp_neg" = yes ] && [ "$pp_n" -ne 0 ]; then
    # cgroup_procs_write_start rejects pid < 0
    printf 'EINVAL\n'
    return 0
  fi
  printf 'pid=%s\n' "$((-pp_n))"
}

mode_bandwidth() {
  [ "$#" -ge 2 ] && [ "$#" -le 3 ] || die "bandwidth QUOTA PERIOD [BURST]"
  bw_quota=$1
  bw_period=$2
  bw_burst=${3:-0}
  for bw_v in "$bw_period" "$bw_burst"; do
    case $bw_v in
      "" | *[!0-9]*) die "not a number: $bw_v" ;;
      *) ;;
    esac
    [ "${#bw_v}" -le 15 ] || die "too many digits: $bw_v"
  done
  case $bw_quota in
    max) ;;
    "" | *[!0-9]*) die "not a number: $bw_quota" ;;
    *) [ "${#bw_quota}" -le 15 ] || die "too many digits: $bw_quota" ;;
  esac
  # kernel/sched/core.c tg_set_bandwidth: min 1 ms, period max 1 s, quota and burst below MAX_BW (2^44 - 1 usec)
  # The validated 15-digit inputs fit exactly in awk's numeric representation.
  awk -v quota="$bw_quota" -v period="$bw_period" -v burst="$bw_burst" 'BEGIN {
    if (quota != "max" && quota + 0 < 1000) print "EINVAL quota-below-1ms"
    else if (period + 0 < 1000) print "EINVAL period-below-1ms"
    else if (period + 0 > 1000000) print "EINVAL period-above-1s"
    else if (quota != "max" && quota + 0 > 17592186044415) print "EINVAL quota-above-max-bw"
    else if (quota != "max" && burst + 0 > quota + 0) print "EINVAL burst-above-quota"
    else print "ok"
  }'
}

mode_reserved_name() {
  [ "$#" -eq 1 ] || die "reserved-name NAME"
  for rn_prefix in cgroup. cpu. cpuset. memory. io. pids. hugetlb. rdma. misc. dmem. irq.; do
    case $1 in
      "$rn_prefix"*)
        printf 'collides prefix=%s\n' "$rn_prefix"
        return 0
        ;;
      *) ;;
    esac
  done
  printf 'ok\n'
}

mode_check_tree() {
  [ "$#" -eq 1 ] || die "check-tree DIR"
  [ -d "$1" ] || die "not a directory: $1"
  ct_root=$(cg_trim "$1")
  ct_bad=0
  ct_dirs=$(find "$1" -type d)
  ct_dirs=$(printf '%s\n' "$ct_dirs" | sort)
  # the loop reads a here-document, not a pipe, so ct_bad survives it
  while IFS= read -r ct_dir; do
    [ "$ct_dir" = "$1" ] && continue
    ct_rel=${ct_dir#"$ct_root"}
    ct_parent=${ct_dir%/*}
    ct_sc=$(cg_words "$ct_dir/cgroup.subtree_control")
    ct_ctrl=$(cg_words "$ct_dir/cgroup.controllers")
    ct_psc=$(cg_words "$ct_parent/cgroup.subtree_control")
    # the no internal process rule: domain controllers need an empty cgroup.procs
    # (cpu, cpuset, perf_event and pids are the threaded controllers, which are exempt)
    ct_domain=
    for ct_t in $ct_sc; do
      case $ct_t in
        cpu | cpuset | perf_event | pids) ;;
        *) ct_domain="$ct_domain $ct_t" ;;
      esac
    done
    if [ -s "$ct_dir/cgroup.procs" ] && [ -n "$ct_domain" ]; then
      printf 'VIOLATION no-internal-process %s%s\n' "$ct_rel" "$ct_domain"
      ct_bad=1
    fi
    # top-down: a cgroup sees exactly what its parent enabled, and enables a subset of that
    if [ "$ct_ctrl" != "$ct_psc" ]; then
      printf 'VIOLATION controllers-differ-from-parent-subtree-control %s\n' "$ct_rel"
      ct_bad=1
    fi
    for ct_t in $ct_sc; do
      case " $ct_ctrl " in
        *" $ct_t "*) ;;
        *)
          printf 'VIOLATION top-down %s %s\n' "$ct_rel" "$ct_t"
          ct_bad=1
          ;;
      esac
    done
  done <<EOF
$ct_dirs
EOF
  [ "$ct_bad" -eq 0 ] || return 1
  printf 'ok\n'
}

mode_live() {
  [ "$#" -eq 0 ] || die "live"
  lv_n=0
  lv_first=none
  if [ -r /proc/self/mounts ]; then
    while read -r _ lv_mp lv_type _; do
      if [ "$lv_type" = cgroup2 ]; then
        lv_n=$((lv_n + 1))
        [ "$lv_first" = none ] && lv_first=$lv_mp
      fi
    done </proc/self/mounts
  fi
  printf 'cgroup2-mounts=%s\n' "$lv_n"
  if [ -r /proc/self/cgroup ]; then
    printf 'self: '
    mode_self_path /proc/self/cgroup
  else
    printf 'self: absent\n'
  fi
  if [ "$lv_first" != none ] && [ -r "$lv_first/cgroup.controllers" ]; then
    lv_ctrl=$(cg_words "$lv_first/cgroup.controllers")
    printf 'controllers=%s\n' "$lv_ctrl"
  else
    printf 'controllers=unreadable\n'
  fi
}

[ "$#" -ge 1 ] || die "usage: cgtool.sh MODE [ARG...] (see the header)"
cg_mode=$1
shift
case $cg_mode in
  self-path) mode_self_path "$@" ;;
  flat-get) mode_flat_get "$@" ;;
  nested-get) mode_nested_get "$@" ;;
  cpu-max) mode_cpu_max "$@" ;;
  view) mode_view "$@" ;;
  common-ancestor) mode_common_ancestor "$@" ;;
  can-move) mode_can_move "$@" ;;
  pid-parse) mode_pid_parse "$@" ;;
  bandwidth) mode_bandwidth "$@" ;;
  reserved-name) mode_reserved_name "$@" ;;
  check-tree) mode_check_tree "$@" ;;
  live) mode_live "$@" ;;
  *) die "unknown mode: $cg_mode" ;;
esac
