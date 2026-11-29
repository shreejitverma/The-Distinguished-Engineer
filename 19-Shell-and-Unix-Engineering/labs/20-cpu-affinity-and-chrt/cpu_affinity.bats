#!/usr/bin/env bats
# Tests for CPU affinity and chrt: the notation converters (pure shell and awk) and the kernel
# facts behind taskset(1) and chrt(1), observed through affinity_probe.c.
# Linux-only facts are asserted on Linux; on Darwin the same probe must report their absence.

setup() {
  load ../lib/lab
  PROBE_SH="$BATS_TEST_DIRNAME/cpu_probe.sh"
  PROBE="$BATS_TEST_TMPDIR/affinity_probe"
  case $(uname -s) in
    Linux) OS=linux ;;
    Darwin) OS=darwin ;;
    *) false ;;
  esac
  # A missing compiler must fail the suite, never skip it.
  "${CC:-cc}" -O2 -Wall -Wextra -pthread -o "$PROBE" "$BATS_TEST_DIRNAME/affinity_probe.c"
}

# field NAME: set F to the value of NAME=VALUE among the words of $output; fail if NAME is absent.
field() {
  local word
  F=
  # shellcheck disable=SC2086,SC2248 # splitting $output into words is the point
  for word in $output; do
    case $word in
      "$1"=*)
        F=${word#*=}
        return 0
        ;;
      *) ;;
    esac
  done
  return 1
}

# need_two_cpus: fail loudly unless this process may run on at least two CPUs; a pinning test
# on a one-CPU box would pass whether or not the pin took effect.
need_two_cpus() {
  local out n
  out=$("$PROBE" show)
  n=${out#allowed=}
  n=${n%% *}
  if [ "$n" -lt 2 ]; then
    echo "this lab needs at least 2 allowed CPUs, found $n" >&2
    return 1
  fi
}

@test "list2mask reproduces the taskset(1) and BusyBox examples under every awk" {
  local awk_cmd awks
  awks=$(lab_awks)
  while IFS= read -r awk_cmd; do
    AWK=$awk_cmd run_lab "$PROBE_SH" list2mask '0-2,6'
    [ "$status" -eq 0 ]
    [ "$output" = 47 ]
    AWK=$awk_cmd run_lab "$PROBE_SH" list2mask '0-10:2'
    [ "$status" -eq 0 ]
    [ "$output" = 555 ]
    AWK=$awk_cmd run_lab "$PROBE_SH" list2mask '0-31:2'
    [ "$status" -eq 0 ]
    [ "$output" = 55555555 ]
    AWK=$awk_cmd run_lab "$PROBE_SH" list2mask '0-3,7'
    [ "$status" -eq 0 ]
    [ "$output" = 8f ]
  done <<<"$awks"
}

@test "mask2list prints the kernel list form and accepts 0x, upper case and comma groups" {
  local awk_cmd awks
  awks=$(lab_awks)
  while IFS= read -r awk_cmd; do
    AWK=$awk_cmd run_lab "$PROBE_SH" mask2list 0x32
    [ "$status" -eq 0 ]
    [ "$output" = '1,4-5' ]
    AWK=$awk_cmd run_lab "$PROBE_SH" mask2list FFFFFFFF
    [ "$status" -eq 0 ]
    [ "$output" = '0-31' ]
    AWK=$awk_cmd run_lab "$PROBE_SH" mask2list 00000003
    [ "$status" -eq 0 ]
    [ "$output" = '0-1' ]
    AWK=$awk_cmd run_lab "$PROBE_SH" mask2list 0x8f
    [ "$status" -eq 0 ]
    [ "$output" = '0-3,7' ]
    AWK=$awk_cmd run_lab "$PROBE_SH" mask2list ffffffff,ffffffff
    [ "$status" -eq 0 ]
    [ "$output" = '0-63' ]
    AWK=$awk_cmd run_lab "$PROBE_SH" mask2list 0
    [ "$status" -eq 0 ]
    [ "$output" = '-' ]
  done <<<"$awks"
}

@test "list and mask conversions round-trip" {
  local list mask
  for list in 0 1 0-3 2,5,9 64-67 0-3,7 1023; do
    run_lab "$PROBE_SH" list2mask "$list"
    [ "$status" -eq 0 ]
    mask=$output
    run_lab "$PROBE_SH" mask2list "$mask"
    [ "$status" -eq 0 ]
    [ "$output" = "$list" ]
  done
}

@test "CPU 1023 needs a 256-digit mask, the 1024-bit limit of glibc cpu_set_t" {
  local mask rest
  run_lab "$PROBE_SH" list2mask 1023
  [ "$status" -eq 0 ]
  mask=$output
  [ "${#mask}" -eq 256 ]
  # The top digit carries bit 1023; every digit below it is zero.
  [ "${mask%"${mask#?}"}" = 8 ]
  rest=${mask#?}
  [ -z "${rest#"${rest%%[!0]*}"}" ]
}

@test "malformed lists and masks exit 2 and print nothing" {
  local bad
  for bad in '3-1' 'a' '0-4:0' '0,,1' '5-' ''; do
    run_lab "$PROBE_SH" list2mask "$bad"
    [ "$status" -eq 2 ]
    [ -z "$output" ]
  done
  for bad in 'xyz' '' '0x' 'ff gg'; do
    run_lab "$PROBE_SH" mask2list "$bad"
    [ "$status" -eq 2 ]
    [ -z "$output" ]
  done
}

@test "show reports the process's own affinity, policy and nice value" {
  local online ncpu
  run "$PROBE" show
  [ "$status" -eq 0 ]
  case $OS in
    linux)
      field policy
      [ "$F" = other ]
      field prio
      [ "$F" = 0 ]
      field online
      online=$F
      field allowed
      [ "$F" -ge 1 ]
      [ "$online" -ge "$F" ]
      ;;
    darwin)
      field allowed
      [ "$F" = 'n/a' ]
      field list
      [ "$F" = 'n/a' ]
      field cpu
      [ "$F" = 'n/a' ]
      ncpu=$(sysctl -n hw.ncpu)
      field online
      [ "$F" = "$ncpu" ]
      ;;
    *) false ;;
  esac
}

@test "set-affinity pins one CPU, sched_getcpu agrees, and the mask survives execve" {
  local first
  case $OS in
    linux)
      need_two_cpus
      run "$PROBE" show
      [ "$status" -eq 0 ]
      field list
      first=${F%%[-,]*}
      # The probe sets its own mask and then execs itself: the second image still sees one CPU.
      run "$PROBE" set-affinity 0 first "$PROBE" show
      [ "$status" -eq 0 ]
      [ "${lines[0]}" = ok ]
      output=${lines[1]}
      field allowed
      [ "$F" = 1 ]
      field list
      [ "$F" = "$first" ]
      field cpu
      [ "$F" = "$first" ]
      ;;
    darwin)
      run "$PROBE" set-affinity 0 first
      [ "$status" -eq 0 ]
      [ "$output" = unsupported ]
      ;;
    *) false ;;
  esac
}

@test "an empty affinity mask is rejected with EINVAL" {
  run "$PROBE" set-affinity 0 empty
  [ "$status" -eq 0 ]
  case $OS in
    linux) [ "$output" = errno=EINVAL ] ;;
    darwin) [ "$output" = unsupported ] ;;
    *) false ;;
  esac
}

@test "children of the shell under test inherit its affinity through fork and exec" {
  local line
  case $OS in
    linux)
      need_two_cpus
      # shellcheck disable=SC2016 # the expansions belong to the shell under test
      run_lab_c '"$1" set-affinity $$ first >/dev/null
        "$1" show
        ( "$1" show )
        x=$("$1" show); echo "$x"
        "$1" show | cat
        "$1" show & wait' sh "$PROBE"
      [ "$status" -eq 0 ]
      [ "${#lines[@]}" -eq 5 ]
      for line in "${lines[@]}"; do
        [[ $line == allowed=1\ * ]]
      done
      ;;
    darwin)
      # shellcheck disable=SC2016 # the expansion belongs to the shell under test
      run_lab_c '( "$1" show )' sh "$PROBE"
      [ "$status" -eq 0 ]
      [[ $output == allowed=n/a\ * ]]
      ;;
    *) false ;;
  esac
}

@test "a pid-style affinity call reaches only the main thread; later threads inherit it" {
  local early before
  run "$PROBE" thread-scope
  [ "$status" -eq 0 ]
  case $OS in
    linux)
      need_two_cpus
      field before
      before=$F
      [ "$before" -ge 2 ]
      field main
      [ "$F" = 1 ]
      # The thread created before the pin keeps the wide mask, the one created after it is narrow.
      field early
      early=$F
      [ "$early" = "$before" ]
      field late
      [ "$F" = 1 ]
      ;;
    darwin) [ "$output" = unsupported ] ;;
    *) false ;;
  esac
}

@test "an unprivileged SCHED_FIFO request fails with EPERM unless RLIMIT_RTPRIO or root allows it" {
  local rtprio euid
  run "$PROBE" limits
  [ "$status" -eq 0 ]
  case $OS in
    linux)
      field rtprio
      rtprio=$F
      field euid
      euid=$F
      run "$PROBE" set-policy 0 fifo 1
      [ "$status" -eq 0 ]
      if [ "$euid" -eq 0 ]; then
        # Root may or may not hold CAP_SYS_NICE inside a container.
        case $output in
          ok | errno=EPERM) ;;
          *) false ;;
        esac
      elif [ "$rtprio" = inf ] || [ "$rtprio" -ge 1 ]; then
        [ "$output" = ok ]
      else
        [ "$output" = errno=EPERM ]
      fi
      ;;
    darwin) [ "$output" = unsupported ] ;;
    *) false ;;
  esac
}

@test "an unprivileged switch to SCHED_IDLE is accepted and the way back needs RLIMIT_NICE >= 20" {
  local nicelim euid to_other
  run "$PROBE" idle-roundtrip
  [ "$status" -eq 0 ]
  case $OS in
    linux)
      field euid
      euid=$F
      field nice_rlimit
      nicelim=$F
      field to_other
      to_other=$F
      field to_idle
      [ "$F" = ok ]
      if [ "$euid" -eq 0 ]; then
        case $to_other in
          ok | EPERM) ;;
          *) false ;;
        esac
      elif [ "$nicelim" = inf ] || [ "$nicelim" -ge 20 ]; then
        [ "$to_other" = ok ]
      else
        [ "$to_other" = EPERM ]
      fi
      ;;
    darwin) [ "$output" = unsupported ] ;;
    *) false ;;
  esac
}

@test "the scheduling policy is inherited by every child of the shell under test" {
  local line
  case $OS in
    linux)
      # shellcheck disable=SC2016 # the expansions belong to the shell under test
      run_lab_c '"$1" set-policy $$ idle 0 >/dev/null
        "$1" show
        ( "$1" show )
        x=$("$1" show); echo "$x"
        "$1" show | cat' sh "$PROBE"
      [ "$status" -eq 0 ]
      [ "${#lines[@]}" -eq 4 ]
      for line in "${lines[@]}"; do
        [[ $line == *\ policy=idle\ * ]]
      done
      # The shell's policy change does not leak into the test process: a fresh probe is still other.
      run "$PROBE" show
      field policy
      [ "$F" = other ]
      ;;
    darwin)
      run "$PROBE" set-policy 0 idle 0
      [ "$status" -eq 0 ]
      [ "$output" = unsupported ]
      ;;
    *) false ;;
  esac
}

@test "priority ranges: Linux 1..99 for real-time and 0 for the rest, macOS a 33-level 15..47" {
  local lo hi
  run "$PROBE" prio-range
  [ "$status" -eq 0 ]
  case $OS in
    linux) [ "$output" = 'range: fifo=1/99 rr=1/99 other=0/0 batch=0/0 idle=0/0' ] ;;
    darwin) [ "$output" = 'range: fifo=15/47 rr=15/47 other=15/47' ] ;;
    *) false ;;
  esac
  # POSIX.1-2024 XSH 2.8.4 requires at least 32 priorities for SCHED_FIFO.
  field fifo
  lo=${F%/*}
  hi=${F#*/}
  [ $((hi - lo + 1)) -ge 32 ]
}

@test "THREAD_AFFINITY_POLICY is not supported on Apple silicon and the probe is inert on Linux" {
  run "$PROBE" darwin-affinity
  [ "$status" -eq 0 ]
  case $OS in
    linux) [ "$output" = not-darwin ] ;;
    darwin)
      case $(uname -m) in
        arm64) [ "$output" = 'thread_policy_set(THREAD_AFFINITY_POLICY)=46 KERN_NOT_SUPPORTED' ] ;;
        x86_64)
          case $output in
            *KERN_SUCCESS | *KERN_NOT_SUPPORTED | *KERN_INVALID_POLICY) ;;
            *) false ;;
          esac
          ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "nproc follows the affinity mask, and OMP_NUM_THREADS overrides it except in BusyBox" {
  local flavor version nproc_path real ncpu
  case $OS in
    linux)
      need_two_cpus
      version=$(nproc --version 2>&1) || true
      nproc_path=$(command -v nproc)
      real=$(readlink -f "$nproc_path")
      case $version in
        *"GNU coreutils"* | *uutils*) flavor=coreutils ;;
        *)
          case ${real##*/} in
            busybox) flavor=busybox ;;
            *) flavor=unknown ;;
          esac
          ;;
      esac
      run "$PROBE" set-affinity 0 first nproc
      [ "$status" -eq 0 ]
      [ "${lines[0]}" = ok ]
      [ "${lines[1]}" = 1 ]
      OMP_NUM_THREADS=3 run "$PROBE" set-affinity 0 first nproc
      [ "$status" -eq 0 ]
      case $flavor in
        coreutils) [ "${lines[1]}" = 3 ] ;;
        busybox) [ "${lines[1]}" = 1 ] ;;
        *) false ;;
      esac
      ;;
    darwin)
      # macOS has no sched_setaffinity, so no mask can narrow what the hardware reports.
      run "$PROBE" show
      field online
      ncpu=$(sysctl -n hw.logicalcpu)
      [ "$F" = "$ncpu" ]
      ;;
    *) false ;;
  esac
}
