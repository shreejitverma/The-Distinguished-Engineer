#!/bin/sh
# cpulist.sh - kernel CPU list and CPU mask arithmetic in POSIX sh; meant to be sourced.
#
# A CPU list is the "0-3,8" form of /proc/irq/N/smp_affinity_list and of the isolcpus= argument.
# A CPU mask is the comma-grouped hex form of /proc/irq/N/smp_affinity: 32-bit chunks, most significant first.
# A set lives in CPU_SET as " 0 1 2 " so membership is a plain `case` test and no unquoted expansion
# is needed (native zsh does not field split, so a `for cpu in $CPU_SET` loop would break there).
# CPU numbers go through cpu_num so a leading zero never reaches shell arithmetic, where "08" is an
# invalid octal constant in bash and dash.

# An arbitrary guard so a typo such as 0-99999999 cannot spin the loops below.
CPU_LIMIT=8191
CPU_SET=" "
CPU_MAX=-1
CN=0

# cpu_has N: succeed when N is in CPU_SET.
cpu_has() {
  case $CPU_SET in
    *" $1 "*) return 0 ;;
    *) ;;
  esac
  return 1
}

# cpu_add N: add N to CPU_SET and track CPU_MAX.
cpu_add() {
  case $CPU_SET in
    *" $1 "*) ;;
    *) CPU_SET="$CPU_SET$1 " ;;
  esac
  [ "$1" -le "$CPU_MAX" ] || CPU_MAX=$1
}

# cpu_num STR: set CN to STR as a plain decimal without leading zeros; fail on non-digits or values above CPU_LIMIT.
cpu_num() {
  case $1 in
    '' | *[!0-9]*) return 1 ;;
    *) ;;
  esac
  CN=$1
  while :; do
    case $CN in
      0?*) CN=${CN#0} ;;
      *) break ;;
    esac
  done
  [ "${#CN}" -le 4 ] && [ "$CN" -le "$CPU_LIMIT" ]
}

# cpu_parse LIST: fill CPU_SET and CPU_MAX from a CPU list; fail on a malformed list.
cpu_parse() {
  CPU_SET=" "
  CPU_MAX=-1
  cp_rest=$1
  case $cp_rest in
    '') return 0 ;;
    ,* | *, | *,,*) return 1 ;;
    *) ;;
  esac
  while [ -n "$cp_rest" ]; do
    case $cp_rest in
      *,*)
        cp_tok=${cp_rest%%,*}
        cp_rest=${cp_rest#*,}
        ;;
      *)
        cp_tok=$cp_rest
        cp_rest=
        ;;
    esac
    case $cp_tok in
      *-*)
        cp_lo=${cp_tok%%-*}
        cp_hi=${cp_tok#*-}
        ;;
      *)
        cp_lo=$cp_tok
        cp_hi=$cp_tok
        ;;
    esac
    cpu_num "$cp_lo" || return 1
    cp_lo=$CN
    cpu_num "$cp_hi" || return 1
    cp_hi=$CN
    [ "$cp_lo" -le "$cp_hi" ] || return 1
    while [ "$cp_lo" -le "$cp_hi" ]; do
      cpu_add "$cp_lo"
      cp_lo=$((cp_lo + 1))
    done
  done
}

# cpu_fmt: print CPU_SET as the canonical list: ascending, no duplicates, ranges collapsed.
cpu_fmt() {
  cf_out=
  cf_start=-1
  cf_i=0
  while [ "$cf_i" -le $((CPU_MAX + 1)) ]; do
    if [ "$cf_i" -le "$CPU_MAX" ] && cpu_has "$cf_i"; then
      [ "$cf_start" -ge 0 ] || cf_start=$cf_i
    elif [ "$cf_start" -ge 0 ]; then
      cf_end=$((cf_i - 1))
      if [ "$cf_start" -eq "$cf_end" ]; then
        cf_piece=$cf_start
      else
        cf_piece=$cf_start-$cf_end
      fi
      cf_out=${cf_out:+$cf_out,}$cf_piece
      cf_start=-1
    fi
    cf_i=$((cf_i + 1))
  done
  printf '%s\n' "$cf_out"
}

# cpu_op OP A B: print the canonical list of A minus B, A and B, or A or B (OP is minus, inter, or union).
cpu_op() {
  co_op=$1
  cpu_parse "$2" || return 1
  co_a=$CPU_SET
  co_amax=$CPU_MAX
  cpu_parse "$3" || return 1
  co_b=$CPU_SET
  co_top=$co_amax
  [ "$CPU_MAX" -le "$co_top" ] || co_top=$CPU_MAX
  CPU_SET=" "
  CPU_MAX=-1
  co_i=0
  while [ "$co_i" -le "$co_top" ]; do
    case $co_a in
      *" $co_i "*) co_ina=1 ;;
      *) co_ina=0 ;;
    esac
    case $co_b in
      *" $co_i "*) co_inb=1 ;;
      *) co_inb=0 ;;
    esac
    case $co_op in
      minus) [ "$co_ina" -eq 1 ] && [ "$co_inb" -eq 0 ] && cpu_add "$co_i" ;;
      inter) [ "$co_ina" -eq 1 ] && [ "$co_inb" -eq 1 ] && cpu_add "$co_i" ;;
      union)
        if [ "$co_ina" -eq 1 ] || [ "$co_inb" -eq 1 ]; then
          cpu_add "$co_i"
        fi
        ;;
      *) return 2 ;;
    esac
    co_i=$((co_i + 1))
  done
  cpu_fmt
}

# cpu_mask NCPUS LIST: print LIST as the kernel prints a CPU mask for an NCPUS-CPU system.
# The kernel's bitmap_string() prints 32-bit chunks separated by commas, most significant first,
# and the top chunk is only as wide as the CPUs it covers (8 CPUs print as two digits).
cpu_mask() {
  cm_n=$1
  case $cm_n in
    '' | *[!0-9]* | 0*) return 1 ;;
    *) ;;
  esac
  [ "${#cm_n}" -le 4 ] && [ "$cm_n" -le 8192 ] || return 1
  cpu_parse "$2" || return 1
  [ "$CPU_MAX" -lt "$cm_n" ] || return 1
  cm_words=$(((cm_n + 31) / 32))
  cm_top=$((cm_n - (cm_words - 1) * 32))
  cm_j=$(((cm_words - 1) * 8 + (cm_top + 3) / 4 - 1))
  while [ "$cm_j" -ge 0 ]; do
    cm_v=0
    cm_b=0
    while [ "$cm_b" -lt 4 ]; do
      cpu_has $((cm_j * 4 + cm_b)) && cm_v=$((cm_v + (1 << cm_b)))
      cm_b=$((cm_b + 1))
    done
    printf '%x' "$cm_v"
    if [ $((cm_j % 8)) -eq 0 ] && [ "$cm_j" -gt 0 ]; then
      printf ','
    fi
    cm_j=$((cm_j - 1))
  done
  printf '\n'
}

# cpu_unmask MASK: print the canonical list of a comma-grouped hex CPU mask.
# Like the kernel's bitmap_parse(), a chunk may not exceed 32 bits (8 hex digits).
cpu_unmask() {
  cu_s=$1
  case $cu_s in
    '' | ,* | *, | *,,* | *[!0-9a-fA-F,]*) return 1 ;;
    *) ;;
  esac
  CPU_SET=" "
  CPU_MAX=-1
  cu_chunk=0
  while [ -n "$cu_s" ]; do
    case $cu_s in
      *,*)
        cu_c=${cu_s##*,}
        cu_s=${cu_s%,*}
        ;;
      *)
        cu_c=$cu_s
        cu_s=
        ;;
    esac
    [ "${#cu_c}" -le 8 ] && [ "$cu_chunk" -lt 256 ] || return 1
    cu_j=$((cu_chunk * 8))
    while [ -n "$cu_c" ]; do
      cu_d=${cu_c#"${cu_c%?}"}
      cu_c=${cu_c%?}
      case $cu_d in
        [0-9]) cu_v=$cu_d ;;
        [aA]) cu_v=10 ;;
        [bB]) cu_v=11 ;;
        [cC]) cu_v=12 ;;
        [dD]) cu_v=13 ;;
        [eE]) cu_v=14 ;;
        [fF]) cu_v=15 ;;
        *) return 1 ;;
      esac
      cu_b=0
      while [ "$cu_b" -lt 4 ]; do
        if [ $((cu_v & (1 << cu_b))) -ne 0 ]; then
          cpu_add $((cu_j * 4 + cu_b))
        fi
        cu_b=$((cu_b + 1))
      done
      cu_j=$((cu_j + 1))
    done
    cu_chunk=$((cu_chunk + 1))
  done
  cpu_fmt
}
