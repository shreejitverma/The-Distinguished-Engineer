#!/usr/bin/env bats
# Tests for the macOS Diagnostics lab.
# Parsing modes run everywhere on fixtures captured from a real macOS 27.3 host.
# Live modes run the real macOS tools; elsewhere they must refuse with "not-darwin" and status 3.
# Live expectations were measured on macOS 27.3 (build 26C5047e, Apple silicon) in 2026-11.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/macdiag.sh"
  FIX="$BATS_TEST_DIRNAME/fixtures"
  FAMILY=$(lab_shell_family)
}

is_darwin() {
  local os
  os=$(uname -s)
  [ "$os" = Darwin ]
}

assert_not_darwin() {
  [ "$status" -eq 3 ]
  [ "$output" = not-darwin ]
}

# --- parsing modes (fixtures) ----------------------------------------------------------------

@test "vmstat-mib: the page size comes from the header and scales every number" {
  run_lab "$PROBE" vmstat-mib "$FIX/vm_stat-arm64.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "page_size=16384
free_mib=1104.5
active_mib=12627.1
inactive_mib=12460.2
speculative_mib=158.6
wired_mib=3870.9
compressor_mib=5800.2
stored_in_compressor_mib=11688.5
anonymous_mib=17045.4
file_backed_mib=8200.4
available_noncompressed_mib=26350.3" ]
  # The same page counts with a 4096-byte header (a synthetic fixture) are exactly a quarter.
  run_lab "$PROBE" vmstat-mib "$FIX/vm_stat-synthetic-4k.txt"
  [ "$status" -eq 0 ]
  case $output in
    "page_size=4096
free_mib=276.1
active_mib=3156.8
inactive_mib=3115.0
speculative_mib=39.6
wired_mib=967.7
compressor_mib=1450.0"*) ;;
    *) false ;;
  esac
}

@test "vmstat-mib: a file with no page size header is an error, not a guess" {
  printf 'Pages free: 10.\n' >"$BATS_TEST_TMPDIR/nohdr.txt"
  run_lab "$PROBE" vmstat-mib "$BATS_TEST_TMPDIR/nohdr.txt"
  [ "$status" -ne 0 ]
  case $output in
    *"no page size header"*) ;;
    *) false ;;
  esac
}

@test "vmstat-rows: the first row after a banner is cumulative totals and K means thousands" {
  run_lab "$PROBE" vmstat-rows "$FIX/vm_stat-interval.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "row=1 kind=totals free=70687 faults=9602314K faults_min=9602314000 pageins=192883K swapouts=17214025
row=2 kind=delta free=68166 faults=41470 faults_min=41470 pageins=145 swapouts=0
row=3 kind=delta free=85049 faults=49357 faults_min=49357 pageins=526 swapouts=0" ]
}

@test "top-sample: the first sample of top -l has no CPU data, the last one does" {
  run_lab "$PROBE" top-sample "$FIX/top-l2.txt" 1
  [ "$status" -eq 0 ]
  [ "$output" = "samples=2
pid=99802 cpu=0.0 state=sleeping command=com.apple.Safari
pid=99549 cpu=0.0 state=sleeping command=iCloudNotificati
pid=99249 cpu=0.0 state=sleeping command=SetStoreUpdateSe" ]
  run_lab "$PROBE" top-sample "$FIX/top-l2.txt" last
  [ "$status" -eq 0 ]
  # Per-process CPU is out of 100 per core, so one process can exceed 100.
  [ "$output" = "samples=2
pid=3008 cpu=124.9 state=running command=contactsd
pid=63395 cpu=76.6 state=running command=spotlightknowled
pid=41322 cpu=65.5 state=running command=MacInCallService" ]
}

@test "pressure-name: the sysctl reports 1, 2 and 4, not the kernel's internal 0 to 3" {
  local pair
  for pair in 1:normal 2:warn 4:critical 0:unknown 3:unknown; do
    run_lab "$PROBE" pressure-name "${pair%%:*}"
    [ "$status" -eq 0 ]
    [ "$output" = "${pair#*:}" ]
  done
}

@test "boottime and loadavg: sysctl prints structs in braces that need parsing" {
  run_lab "$PROBE" boottime '{ sec = 1795319719, usec = 926544 } Sat Nov 21 22:55:19 2026' 1795925000
  [ "$status" -eq 0 ]
  [ "$output" = "uptime_secs=605281 days=7" ]
  run_lab "$PROBE" loadavg '{ 27.08 23.63 21.91 }'
  [ "$status" -eq 0 ]
  [ "$output" = "load1=27.08 load5=23.63 load15=21.91" ]
}

# --- live modes -------------------------------------------------------------------------------

@test "platform: reports darwin only on Darwin" {
  run_lab "$PROBE" platform
  [ "$status" -eq 0 ]
  if is_darwin; then
    [ "$output" = darwin ]
  else
    [ "$output" = other ]
  fi
}

@test "tool-presence: the stock diagnostic tools exist and the Linux names do not" {
  run_lab "$PROBE" tool-presence
  if is_darwin; then
    [ "$status" -eq 0 ]
    local t
    for t in vm_stat sample spindump fs_usage dtruss dtrace sysctl powermetrics nettop netstat leaks vmmap heap footprint \
      sysdiagnose system_profiler iostat ps atos lldb memory_pressure lsmp ktrace tailspin taskpolicy lsof log top; do
      case $output in
        *"
$t=/"* | "$t=/"*) ;;
        *) echo "missing: $t" >&2 && false ;;
      esac
    done
    for t in vmstat free mpstat pidstat sar ss strace ltrace perf bpftrace journalctl; do
      case $output in
        *"
$t=missing"*) ;;
        *) echo "unexpectedly present: $t" >&2 && false ;;
      esac
    done
    case $output in
      *"
lsof=/usr/sbin/lsof"*) ;;
      *) false ;;
    esac
  else
    assert_not_darwin
  fi
}

@test "pagesize-check: hw.pagesize equals the vm_stat header page size" {
  run_lab "$PROBE" pagesize-check
  if is_darwin; then
    [ "$status" -eq 0 ]
    case $output in
      "sysctl="[0-9]*" vm_stat="[0-9]*) ;;
      *) false ;;
    esac
    local sc=${output#sysctl=} vs
    vs=${sc#* vm_stat=}
    sc=${sc%% *}
    [ "$sc" = "$vs" ]
    [ "$sc" -ge 4096 ]
  else
    assert_not_darwin
  fi
}

@test "memsize-check: hw.memsize equals pages times page size in memory_pressure" {
  run_lab "$PROBE" memsize-check
  if is_darwin; then
    [ "$status" -eq 0 ]
    case $output in
      "hw.memsize="[0-9]*"
memory_pressure: The system has "[0-9]*" ("[0-9]*" pages with a page size of "[0-9]*").") ;;
      *) false ;;
    esac
  else
    assert_not_darwin
  fi
}

@test "ps-stopped: a SIGSTOPped process shows state T in BSD ps" {
  run_lab "$PROBE" ps-stopped
  if is_darwin; then
    [ "$status" -eq 0 ]
    case $output in
      stat=T*) ;;
      *) false ;;
    esac
  else
    assert_not_darwin
  fi
}

@test "sample-sleep: sample shows a blocked sleep inside nanosleep" {
  run_lab "$PROBE" sample-sleep "$BATS_TEST_TMPDIR"
  if is_darwin; then
    [ "$status" -eq 0 ]
    [ "$output" = "Call graph:=yes
nanosleep=yes
__semwait_signal=yes
Physical footprint:=yes" ]
    # The report is a file in the work directory, with the call graph for the one thread.
    grep -q 'Thread_' "$BATS_TEST_TMPDIR/sample.txt"
  else
    assert_not_darwin
  fi
}

@test "footprint: touched heap raises footprint and RSS, untouched heap raises neither" {
  run_lab "$PROBE" footprint "$BATS_TEST_TMPDIR" touch 64
  if ! is_darwin; then
    assert_not_darwin
    return 0
  fi
  [ "$status" -eq 0 ]
  local t=$output
  run_lab "$PROBE" footprint "$BATS_TEST_TMPDIR" untouched 64
  [ "$status" -eq 0 ]
  local u=$output
  local tfp tr tv ufp ur uv
  tfp=${t#*footprint_bytes=}
  tfp=${tfp%% *}
  tr=${t#*rss_kib=}
  tr=${tr%% *}
  tv=${t#*vsz_kib=}
  ufp=${u#*footprint_bytes=}
  ufp=${ufp%% *}
  ur=${u#*rss_kib=}
  ur=${ur%% *}
  uv=${u#*vsz_kib=}
  # 64 MiB touched: footprint and RSS both carry it.
  [ "$tfp" -ge $((64 * 1048576)) ]
  [ "$tr" -ge $((64 * 1024)) ]
  # 64 MiB reserved but untouched: footprint and RSS stay small.
  [ "$ufp" -lt $((16 * 1048576)) ]
  [ "$ur" -lt $((16 * 1024)) ]
  # The virtual sizes are within 4 MiB of each other: VSZ cannot tell the two apart.
  local diff=$((tv - uv))
  [ "${diff#-}" -lt 4096 ]
}

@test "priv-gate: fs_usage and dtrace refuse a non-root caller with their own messages" {
  run_lab "$PROBE" priv-gate
  if ! is_darwin; then
    assert_not_darwin
    return 0
  fi
  [ "$status" -eq 0 ]
  local uid
  uid=$(id -u)
  case $uid in
    0) [ "$output" = uid=0 ] ;;
    *)
      [ "$output" = "uid=nonzero
fs_usage_rc=1
fs_usage_msg='fs_usage' must be run as root...
dtrace_rc=1
dtrace_msg=dtrace: failed to initialize dtrace: DTrace requires additional privileges" ]
      ;;
  esac
}

@test "log-roundtrip: log emit then log show keeps default, error and fault, drops debug" {
  run_lab "$PROBE" log-roundtrip
  if ! is_darwin; then
    assert_not_darwin
    return 0
  fi
  [ "$status" -eq 0 ]
  local all=${output#with_info_debug=} dflt
  dflt=${all#*
default_view=}
  all=${all%%
*}
  # With --info and --debug the store holds Df, E and F; Db (debug) is never persisted.
  local tok
  for tok in Df E F; do
    case " $all " in
      *" $tok "*) ;;
      *) echo "missing $tok in: $all" >&2 && false ;;
    esac
  done
  case " $all " in
    *" Db "*) false ;;
    *) ;;
  esac
  # The default view hides info: exactly Df E F.
  [ "$dflt" = "Df E F" ]
}

@test "utility-features: stock macOS userland is BSD, not GNU" {
  run_lab "$PROBE" utility-features "$BATS_TEST_TMPDIR"
  if ! is_darwin; then
    assert_not_darwin
    return 0
  fi
  [ "$status" -eq 0 ]
  [ "$output" = "date_d=no
date_r_epoch=yes
grep_P=no
ps_sort=no
stat_c=no
stat_f=yes
sed_i_bare=no
sed_i_empty_suffix=yes
timeout=yes" ]
}

# --- shell-specific behavior -----------------------------------------------------------------

@test "log: native zsh shadows /usr/bin/log with a builtin, every other shell finds the tool" {
  run_lab_c 'command -v log'
  local have=no
  [ -x /usr/bin/log ] && have=yes
  case $FAMILY in
    zsh)
      # The zsh/watch builtin named log is on by default; it exists on every platform.
      [ "$status" -eq 0 ]
      [ "$output" = log ]
      run_lab_c 'type log'
      case $output in
        *"shell builtin"*) ;;
        *) false ;;
      esac
      if [ "$have" = yes ]; then
        run_lab_c 'log show --last 1s'
        [ "$status" -ne 0 ]
        case $output in
          *"too many arguments"*) ;;
          *) false ;;
        esac
      fi
      ;;
    bash | zsh-sh | dash | ksh93 | mksh | yash | posh | busybox)
      if [ "$have" = yes ]; then
        [ "$status" -eq 0 ]
        [ "$output" = /usr/bin/log ]
      else
        [ "$status" -ne 0 ]
      fi
      ;;
    *) false ;;
  esac
}
