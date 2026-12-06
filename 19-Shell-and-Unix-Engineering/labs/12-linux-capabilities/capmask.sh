#!/bin/sh
# shellcheck shell=sh
# capmask.sh - decode, encode, and model Linux capability masks in pure POSIX sh.
# Part of 19-Shell-and-Unix-Engineering/12-Linux-System-Interfaces/Linux-Capabilities
#
#   capmask.sh decode HEX                 print the capability names set in a /proc mask
#   capmask.sh encode NAME...             print the 16-digit mask for names (CAP_X, X, or an index)
#   capmask.sh exec [OPTIONS]             model the execve(2) transformation of capabilities
#   capmask.sh proc [PID]                 decode the five sets of /proc/PID/status
#
# Masks are held as 64-character strings of 0 and 1, bit 0 first, so no shell needs
# 64-bit arithmetic (POSIX requires only signed long arithmetic).
# Capability names are the 41 of Linux include/uapi/linux/capability.h (CAP_LAST_CAP = 40, as of 2026-11).

set -eu

LAST_CAP=40

# name_of INDEX: set NAME to the capability name (without CAP_), or "N" for an unknown index.
# A case statement, not a word list, because native zsh does not field split `$var`.
name_of() {
  case $1 in
    0) NAME=CHOWN ;;
    1) NAME=DAC_OVERRIDE ;;
    2) NAME=DAC_READ_SEARCH ;;
    3) NAME=FOWNER ;;
    4) NAME=FSETID ;;
    5) NAME=KILL ;;
    6) NAME=SETGID ;;
    7) NAME=SETUID ;;
    8) NAME=SETPCAP ;;
    9) NAME=LINUX_IMMUTABLE ;;
    10) NAME=NET_BIND_SERVICE ;;
    11) NAME=NET_BROADCAST ;;
    12) NAME=NET_ADMIN ;;
    13) NAME=NET_RAW ;;
    14) NAME=IPC_LOCK ;;
    15) NAME=IPC_OWNER ;;
    16) NAME=SYS_MODULE ;;
    17) NAME=SYS_RAWIO ;;
    18) NAME=SYS_CHROOT ;;
    19) NAME=SYS_PTRACE ;;
    20) NAME=SYS_PACCT ;;
    21) NAME=SYS_ADMIN ;;
    22) NAME=SYS_BOOT ;;
    23) NAME=SYS_NICE ;;
    24) NAME=SYS_RESOURCE ;;
    25) NAME=SYS_TIME ;;
    26) NAME=SYS_TTY_CONFIG ;;
    27) NAME=MKNOD ;;
    28) NAME=LEASE ;;
    29) NAME=AUDIT_WRITE ;;
    30) NAME=AUDIT_CONTROL ;;
    31) NAME=SETFCAP ;;
    32) NAME=MAC_OVERRIDE ;;
    33) NAME=MAC_ADMIN ;;
    34) NAME=SYSLOG ;;
    35) NAME=WAKE_ALARM ;;
    36) NAME=BLOCK_SUSPEND ;;
    37) NAME=AUDIT_READ ;;
    38) NAME=PERFMON ;;
    39) NAME=BPF ;;
    40) NAME=CHECKPOINT_RESTORE ;;
    *) NAME=$1 ;;
  esac
}

# index_of NAME: set INDEX from CAP_NAME, NAME, or a decimal index; INDEX is empty when unknown.
index_of() {
  io_n=${1#CAP_}
  case $io_n in
    CHOWN) INDEX=0 ;;
    DAC_OVERRIDE) INDEX=1 ;;
    DAC_READ_SEARCH) INDEX=2 ;;
    FOWNER) INDEX=3 ;;
    FSETID) INDEX=4 ;;
    KILL) INDEX=5 ;;
    SETGID) INDEX=6 ;;
    SETUID) INDEX=7 ;;
    SETPCAP) INDEX=8 ;;
    LINUX_IMMUTABLE) INDEX=9 ;;
    NET_BIND_SERVICE) INDEX=10 ;;
    NET_BROADCAST) INDEX=11 ;;
    NET_ADMIN) INDEX=12 ;;
    NET_RAW) INDEX=13 ;;
    IPC_LOCK) INDEX=14 ;;
    IPC_OWNER) INDEX=15 ;;
    SYS_MODULE) INDEX=16 ;;
    SYS_RAWIO) INDEX=17 ;;
    SYS_CHROOT) INDEX=18 ;;
    SYS_PTRACE) INDEX=19 ;;
    SYS_PACCT) INDEX=20 ;;
    SYS_ADMIN) INDEX=21 ;;
    SYS_BOOT) INDEX=22 ;;
    SYS_NICE) INDEX=23 ;;
    SYS_RESOURCE) INDEX=24 ;;
    SYS_TIME) INDEX=25 ;;
    SYS_TTY_CONFIG) INDEX=26 ;;
    MKNOD) INDEX=27 ;;
    LEASE) INDEX=28 ;;
    AUDIT_WRITE) INDEX=29 ;;
    AUDIT_CONTROL) INDEX=30 ;;
    SETFCAP) INDEX=31 ;;
    MAC_OVERRIDE) INDEX=32 ;;
    MAC_ADMIN) INDEX=33 ;;
    SYSLOG) INDEX=34 ;;
    WAKE_ALARM) INDEX=35 ;;
    BLOCK_SUSPEND) INDEX=36 ;;
    AUDIT_READ) INDEX=37 ;;
    PERFMON) INDEX=38 ;;
    BPF) INDEX=39 ;;
    CHECKPOINT_RESTORE) INDEX=40 ;;
    '' | *[!0-9]*) INDEX= ;;
    *) INDEX=$io_n ;;
  esac
  if [ -n "$INDEX" ] && [ "$INDEX" -gt 63 ]; then INDEX=; fi
}

die() {
  printf 'capmask: %s\n' "$*" >&2
  exit 2
}

# hex_to_bits HEX: set BITS to 64 characters, bit 0 first, from up to 16 hex digits.
hex_to_bits() {
  hb_h=${1#0x}
  hb_h=${hb_h#0X}
  [ -n "$hb_h" ] || die "empty mask"
  while [ "${#hb_h}" -lt 16 ]; do hb_h=0$hb_h; done
  [ "${#hb_h}" -eq 16 ] || die "mask longer than 16 hex digits: $1"
  BITS=
  while [ -n "$hb_h" ]; do
    hb_rest=${hb_h%?}
    hb_d=${hb_h#"$hb_rest"}
    hb_h=$hb_rest
    case $hb_d in
      0) BITS=${BITS}0000 ;;
      1) BITS=${BITS}1000 ;;
      2) BITS=${BITS}0100 ;;
      3) BITS=${BITS}1100 ;;
      4) BITS=${BITS}0010 ;;
      5) BITS=${BITS}1010 ;;
      6) BITS=${BITS}0110 ;;
      7) BITS=${BITS}1110 ;;
      8) BITS=${BITS}0001 ;;
      9) BITS=${BITS}1001 ;;
      a | A) BITS=${BITS}0101 ;;
      b | B) BITS=${BITS}1101 ;;
      c | C) BITS=${BITS}0011 ;;
      d | D) BITS=${BITS}1011 ;;
      e | E) BITS=${BITS}0111 ;;
      f | F) BITS=${BITS}1111 ;;
      *) die "not a hex digit: $hb_d" ;;
    esac
  done
}

# bits_to_hex BITS: set HEX to 16 lowercase hex digits.
bits_to_hex() {
  bh_b=$1
  HEX=
  while [ -n "$bh_b" ]; do
    bh_rest=${bh_b#????}
    bh_n=${bh_b%"$bh_rest"}
    bh_b=$bh_rest
    case $bh_n in
      0000) bh_d=0 ;;
      1000) bh_d=1 ;;
      0100) bh_d=2 ;;
      1100) bh_d=3 ;;
      0010) bh_d=4 ;;
      1010) bh_d=5 ;;
      0110) bh_d=6 ;;
      1110) bh_d=7 ;;
      0001) bh_d=8 ;;
      1001) bh_d=9 ;;
      0101) bh_d=a ;;
      1101) bh_d=b ;;
      0011) bh_d=c ;;
      1011) bh_d=d ;;
      0111) bh_d=e ;;
      1111) bh_d=f ;;
      *) die "internal: bad nibble $bh_n" ;;
    esac
    HEX=$bh_d$HEX
  done
}

# bits_op OP A B: set R to the bitwise AND, OR, or ANDNOT (A and not B) of two bit strings.
bits_op() {
  bo_op=$1
  bo_a=$2
  bo_b=$3
  R=
  while [ -n "$bo_a" ]; do
    bo_ar=${bo_a#?}
    bo_br=${bo_b#?}
    bo_x=${bo_a%"$bo_ar"}
    bo_y=${bo_b%"$bo_br"}
    case $bo_op in
      and) if [ "$bo_x" = 1 ] && [ "$bo_y" = 1 ]; then R=${R}1; else R=${R}0; fi ;;
      or) if [ "$bo_x" = 1 ] || [ "$bo_y" = 1 ]; then R=${R}1; else R=${R}0; fi ;;
      andnot) if [ "$bo_x" = 1 ] && [ "$bo_y" = 0 ]; then R=${R}1; else R=${R}0; fi ;;
      *) die "internal: bad op $bo_op" ;;
    esac
    bo_a=$bo_ar
    bo_b=$bo_br
  done
}

# valid_mask: set VALID to the bit string with bits 0..LAST_CAP set (CAP_VALID_MASK).
valid_mask() {
  VALID=
  vm_i=0
  while [ "$vm_i" -lt 64 ]; do
    if [ "$vm_i" -le "$LAST_CAP" ]; then VALID=${VALID}1; else VALID=${VALID}0; fi
    vm_i=$((vm_i + 1))
  done
}

# mask_arg HEX: set M to the bit string of HEX limited to valid capabilities.
mask_arg() {
  hex_to_bits "$1"
  valid_mask
  bits_op and "$BITS" "$VALID"
  M=$R
}

do_decode() {
  [ "$#" -eq 1 ] || die "usage: decode HEX"
  hex_to_bits "$1"
  dd_i=0
  dd_any=no
  dd_rest=$BITS
  while [ -n "$dd_rest" ]; do
    dd_next=${dd_rest#?}
    dd_c=${dd_rest%"$dd_next"}
    dd_rest=$dd_next
    if [ "$dd_c" = 1 ]; then
      name_of "$dd_i"
      case $NAME in
        *[!0-9]*) printf 'CAP_%s\n' "$NAME" ;;
        *) printf 'CAP_%s (unassigned)\n' "$NAME" ;;
      esac
      dd_any=yes
    fi
    dd_i=$((dd_i + 1))
  done
  [ "$dd_any" = yes ] || printf 'none\n'
}

do_encode() {
  en_bits=
  en_i=0
  en_set=
  for en_n in ${1+"$@"}; do
    index_of "$en_n"
    [ -n "$INDEX" ] || die "unknown capability: $en_n"
    en_set="$en_set $INDEX "
  done
  while [ "$en_i" -lt 64 ]; do
    case $en_set in
      *" $en_i "*) en_bits=${en_bits}1 ;;
      *) en_bits=${en_bits}0 ;;
    esac
    en_i=$((en_i + 1))
  done
  bits_to_hex "$en_bits"
  printf '%s\n' "$HEX"
}

# do_exec: P'(permitted) = (pI & fI) | (fP & pB) | pA', after the root special cases of
# security/commoncap.c cap_bprm_creds_from_file and handle_privileged_root.
do_exec() {
  zero=0000000000000000
  mask_arg "$zero"
  pI=$M pA=$M pP=$M fP=$M fI=$M
  valid_mask
  pB=$VALID # a fresh init has a full bounding set
  fE=0 has_fcap=no mode=nonroot nnp=no
  while [ "$#" -gt 0 ]; do
    case $1 in
      --pi | --pb | --pa | --pp | --fp | --fi)
        [ "$#" -ge 2 ] || die "$1 needs a mask"
        opt=$1
        mask_arg "$2"
        case $opt in
          --pi) pI=$M ;;
          --pb) pB=$M ;;
          --pa) pA=$M ;;
          --pp) pP=$M ;;
          --fp) fP=$M has_fcap=yes ;;
          --fi) fI=$M has_fcap=yes ;;
          *) die "internal: $opt" ;;
        esac
        shift 2
        ;;
      --fe)
        fE=1
        has_fcap=yes
        shift
        ;;
      --root)
        mode=root
        shift
        ;;
      --suid-root)
        mode=suid-root
        shift
        ;;
      --nnp)
        nnp=yes
        shift
        ;;
      *) die "unknown option: $1" ;;
    esac
  done

  # pP' = (pB & fP) | (pI & fI); a file without the xattr contributes nothing
  bits_op and "$pB" "$fP"
  new_a=$R
  bits_op and "$pI" "$fI"
  bits_op or "$new_a" "$R"
  newP=$R
  eff=$fE

  # a "capability-dumb" file (effective bit set) must obtain every file-permitted capability
  if [ "$fE" = 1 ]; then
    bits_op andnot "$fP" "$newP"
    case $R in
      *1*)
        printf 'EPERM capability-dumb\n'
        return 1
        ;;
      *) ;;
    esac
  fi

  # handle_privileged_root: a root exec, or a set-user-ID-root exec, replaces the file sets
  id_changed=no
  [ "$mode" != suid-root ] || id_changed=yes
  if [ "$mode" != nonroot ]; then
    if [ "$has_fcap" = yes ] && [ "$mode" = suid-root ]; then
      # file capabilities win over set-user-ID-root: handle_privileged_root returns early,
      # so the process gains only the file's sets and the file's own effective bit
      :
    else
      bits_op or "$pB" "$pI"
      newP=$R
      # the effective bit is forced on when the effective UID is 0
      eff=1
    fi
  fi

  # no_new_privs: execve may not grant anything the caller did not already have
  if [ "$nnp" = yes ]; then
    bits_op andnot "$newP" "$pP"
    gained=no
    case $R in
      *1*) gained=yes ;;
      *) ;;
    esac
    if [ "$id_changed" = yes ] || [ "$gained" = yes ]; then
      bits_op and "$newP" "$pP"
      newP=$R
    fi
  fi

  # file capabilities or an ID change cancel the ambient set
  newA=$pA
  if [ "$has_fcap" = yes ] || [ "$id_changed" = yes ]; then
    mask_arg "$zero"
    newA=$M
  fi
  bits_op or "$newP" "$newA"
  newP=$R
  if [ "$eff" = 1 ]; then newE=$newP; else newE=$newA; fi

  bits_to_hex "$newP"
  printf "pP'=%s\n" "$HEX"
  bits_to_hex "$newE"
  printf "pE'=%s\n" "$HEX"
  bits_to_hex "$newA"
  printf "pA'=%s\n" "$HEX"
}

do_proc() {
  pid=${1:-self}
  # Not "status": zsh reserves that name as a read-only alias of $?.
  status_file=/proc/$pid/status
  if [ ! -r "$status_file" ]; then
    printf 'procfs: unavailable\n'
    return 0
  fi
  # Snapshot the file with one cat before parsing: the kernel regenerates it on every read, and a
  # shell's read builtin re-reads from saved offsets (bash 3.2 seeks back after each line), so
  # a field that changes width between reads (VmRSS, the context switch counts) can make it
  # skip a line.
  text=$(cat "$status_file") || return 1
  while read -r key value rest; do
    case $key in
      CapInh: | CapPrm: | CapEff: | CapBnd: | CapAmb:)
        printf '%s %s\n' "${key%:}" "$value"
        ;;
      *) ;;
    esac
  done <<EOF
$text
EOF
}

action=${1-help}
[ "$#" -eq 0 ] || shift
case $action in
  # ${1+"$@"}, not a bare "$@": under set -u, posh 0.14.1 rejects "$@" with no parameters
  # ("@: parameter not set") although POSIX exempts @ and * from the nounset check.
  decode) do_decode ${1+"$@"} ;;
  encode) do_encode ${1+"$@"} ;;
  exec) do_exec ${1+"$@"} ;;
  proc) do_proc ${1+"$@"} ;;
  *)
    printf 'usage: capmask.sh decode HEX | encode NAME... | exec [OPTIONS] | proc [PID]\n' >&2
    exit 2
    ;;
esac
