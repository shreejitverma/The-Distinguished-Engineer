#!/bin/sh
# macdiag: probes for the macOS Diagnostics lab.
# Usage: macdiag.sh MODE [ARG...]
#
# Parsing modes work on captured text everywhere (fixtures from a real macOS 27.3 host):
#   vmstat-mib FILE        vm_stat snapshot -> page size and MiB per category
#   vmstat-rows FILE       vm_stat -c N S output -> which row is cumulative totals, which are deltas
#   top-sample FILE N      top -l output (-stats pid,cpu,state,command) -> rows of sample N or "last"
#   pressure-name N        kern.memorystatus_vm_pressure_level value -> name
#   boottime STRING NOW    sysctl kern.boottime text -> uptime seconds
#   loadavg STRING         sysctl vm.loadavg text -> three load averages
# Live modes need macOS and exit 3 with "not-darwin" elsewhere:
#   platform                          darwin or other (always works)
#   tool-presence                     where each stock diagnostic tool lives
#   pagesize-check                    hw.pagesize against the vm_stat header
#   memsize-check                     hw.memsize against memory_pressure's first line
#   ps-stopped                        BSD ps state letter of a SIGSTOPped process
#   sample-sleep                      sample(1) of a blocked process shows the syscall stack
#   footprint WORKDIR MODE MIB        touched versus untouched heap: footprint, RSS, VSZ
#   priv-gate                         fs_usage and dtrace refuse a non-root caller
#   log-roundtrip                     log emit then log show: which levels persist
set -u

die() {
  printf 'macdiag: %s\n' "$*" >&2
  exit 2
}

need_darwin() {
  os=$(uname -s)
  if [ "$os" != Darwin ]; then
    echo not-darwin
    exit 3
  fi
}

# --- parsing modes ---------------------------------------------------------------------------

vmstat_mib() {
  [ -r "$1" ] || die "cannot read $1"
  awk '
    /^Mach Virtual Memory Statistics/ {
      for (i = 1; i <= NF; i++) {
        if ($i == "size") {
          ps = $(i + 2) + 0
        }
      }
      next
    }
    /^[A-Za-z"].*:[ ]+[0-9]+\.$/ {
      line = $0
      sub(/\.$/, "", line)
      n = split(line, parts, ":")
      key = parts[1]
      gsub(/"/, "", key)
      val = parts[n]
      gsub(/[ \t]/, "", val)
      pages[key] = val + 0
    }
    function mib(name) {
      return pages[name] * ps / 1048576
    }
    END {
      if (ps == 0) {
        print "no page size header" > "/dev/stderr"
        exit 1
      }
      printf "page_size=%d\n", ps
      printf "free_mib=%.1f\n", mib("Pages free")
      printf "active_mib=%.1f\n", mib("Pages active")
      printf "inactive_mib=%.1f\n", mib("Pages inactive")
      printf "speculative_mib=%.1f\n", mib("Pages speculative")
      printf "wired_mib=%.1f\n", mib("Pages wired down")
      printf "compressor_mib=%.1f\n", mib("Pages occupied by compressor")
      printf "stored_in_compressor_mib=%.1f\n", mib("Pages stored in compressor")
      printf "anonymous_mib=%.1f\n", mib("Anonymous pages")
      printf "file_backed_mib=%.1f\n", mib("File-backed pages")
      # AVAILABLE_NON_COMPRESSED_MEMORY in xnu doc/vm/memorystatus_notify.md.
      avail = pages["Pages active"] + pages["Pages inactive"] + pages["Pages free"] + pages["Pages speculative"]
      printf "available_noncompressed_mib=%.1f\n", avail * ps / 1048576
    }
  ' "$1"
}

vmstat_rows() {
  [ -r "$1" ] || die "cannot read $1"
  awk '
    function expand(tok,    last, base) {
      last = substr(tok, length(tok), 1)
      base = substr(tok, 1, length(tok) - 1) + 0
      if (last == "K") return base * 1000
      if (last == "M") return base * 1000000
      if (last == "G") return base * 1000000000
      return tok + 0
    }
    /^Mach Virtual Memory Statistics/ { row = 0; next }
    $1 == "free" { next }
    NF == 22 {
      row++
      kind = (row == 1) ? "totals" : "delta"
      printf "row=%d kind=%s free=%s faults=%s faults_min=%.0f pageins=%s swapouts=%s\n", row, kind, $1, $8, expand($8), $19, $22
    }
  ' "$1"
}

top_sample() {
  [ -r "$1" ] || die "cannot read $1"
  awk -v want="$2" '
    /^Processes:/ { n++ }
    { lines[NR] = $0; idx[NR] = n }
    END {
      if (want == "last") want = n
      printf "samples=%d\n", n
      for (i = 1; i <= NR; i++) {
        if (idx[i] != want) continue
        if (lines[i] ~ /^[0-9]+[ ]+[0-9.]+[ ]+[a-z]+[ ]+/) {
          split(lines[i], f, " ")
          cmd = lines[i]
          sub(/^[0-9]+[ ]+[0-9.]+[ ]+[a-z]+[ ]+/, "", cmd)
          sub(/[ ]+$/, "", cmd)
          printf "pid=%s cpu=%s state=%s command=%s\n", f[1], f[2], f[3], cmd
        }
      }
    }
  ' "$1"
}

pressure_name() {
  # The sysctl returns the dispatch constants DISPATCH_MEMORYPRESSURE_NORMAL/WARN/CRITICAL.
  case $1 in
    1) echo normal ;;
    2) echo warn ;;
    4) echo critical ;;
    *) echo unknown ;;
  esac
}

boottime() {
  boot=$(printf '%s\n' "$1" | sed -n 's/.*sec = \([0-9][0-9]*\),.*/\1/p')
  [ -n "$boot" ] || die "no sec = field in: $1"
  up=$(($2 - boot))
  printf 'uptime_secs=%d days=%d\n' "$up" "$((up / 86400))"
}

loadavg() {
  printf '%s\n' "$1" | sed 's/[{}]//g' | awk '{ printf "load1=%s load5=%s load15=%s\n", $1, $2, $3 }'
}

# --- live modes ------------------------------------------------------------------------------

stock_path() {
  PATH=/usr/bin:/bin:/usr/sbin:/sbin
  export PATH
}

tool_presence() {
  for t in vm_stat sample spindump fs_usage dtruss dtrace sysctl powermetrics nettop netstat leaks vmmap heap footprint \
    sysdiagnose system_profiler iostat ps atos lldb memory_pressure lsmp ktrace tailspin taskpolicy lsof log top; do
    found=missing
    for d in /usr/bin /bin /usr/sbin /sbin; do
      if [ -x "$d/$t" ]; then
        found="$d/$t"
        break
      fi
    done
    printf '%s=%s\n' "$t" "$found"
  done
  # Linux tools with no stock macOS counterpart of the same name.
  for t in vmstat free mpstat pidstat sar ss strace ltrace perf bpftrace journalctl; do
    found=missing
    for d in /usr/bin /bin /usr/sbin /sbin; do
      if [ -x "$d/$t" ]; then
        found="$d/$t"
        break
      fi
    done
    printf '%s=%s\n' "$t" "$found"
  done
}

pagesize_check() {
  stock_path
  sc=$(sysctl -n hw.pagesize)
  vs=$(vm_stat | awk '/^Mach Virtual Memory Statistics/ { for (i = 1; i <= NF; i++) if ($i == "size") print $(i + 2) }')
  printf 'sysctl=%s vm_stat=%s\n' "$sc" "$vs"
  [ "$sc" = "$vs" ]
}

memsize_check() {
  stock_path
  mem=$(sysctl -n hw.memsize)
  first=$(memory_pressure | sed -n '1p')
  printf 'hw.memsize=%s\nmemory_pressure: %s\n' "$mem" "$first"
  # "The system has 38654705664 (2359296 pages with a page size of 16384)."
  words=$(printf '%s\n' "$first" | tr -d '().')
  # shellcheck disable=SC2086,SC2248 # intentional word splitting into positional parameters
  set -- $words
  [ "$4" = "$mem" ] && [ "$(($5 * ${12}))" = "$mem" ]
}

wait_exec() {
  # wait_exec PID: poll until the background child has exec'd /bin/sleep (a kill or a sample
  # taken between fork and exec would hit the shell, not the program).
  tries=100
  while [ "$tries" -gt 0 ]; do
    comm=$(ps -o comm= -p "$1" 2>/dev/null)
    case $comm in
      */sleep) return 0 ;;
      *) ;;
    esac
    tries=$((tries - 1))
    sleep 0.1
  done
  return 1
}

ps_stopped() {
  stock_path
  /bin/sleep 30 &
  pid=$!
  wait_exec "$pid" || {
    kill "$pid"
    die "child never exec'd"
  }
  kill -STOP "$pid"
  tries=100
  st=
  while [ "$tries" -gt 0 ]; do
    st=$(ps -o stat= -p "$pid")
    case $st in
      T*) break ;;
      *) ;;
    esac
    tries=$((tries - 1))
    sleep 0.1
  done
  kill -CONT "$pid"
  kill "$pid"
  wait "$pid" 2>/dev/null
  st=$(printf '%s\n' "$st" | tr -d ' ')
  printf 'stat=%s\n' "$st"
}

sample_sleep() {
  stock_path
  [ -d "${1:-}" ] || die "usage: sample-sleep WORKDIR"
  /bin/sleep 30 &
  pid=$!
  wait_exec "$pid" || {
    kill "$pid"
    die "child never exec'd"
  }
  sample "$pid" 1 -file "$1/sample.txt" >/dev/null 2>&1
  rc=$?
  kill "$pid"
  wait "$pid" 2>/dev/null
  [ "$rc" -eq 0 ] || die "sample exited $rc"
  for sym in "Call graph:" nanosleep __semwait_signal "Physical footprint:"; do
    if grep -q -- "$sym" "$1/sample.txt"; then
      printf '%s=yes\n' "$sym"
    else
      printf '%s=no\n' "$sym"
    fi
  done
}

footprint_probe() {
  stock_path
  work=${1:-}
  mode=${2:-}
  mib=${3:-}
  [ -d "$work" ] && [ -n "$mode" ] && [ -n "$mib" ] || die "usage: footprint WORKDIR touch|untouched MIB"
  here=$(dirname "$0")
  "${CC:-cc}" -Wall -Wextra -Werror -o "$work/memprobe" "$here/memprobe.c" || die "compile failed"
  "$work/memprobe" "$mode" "$mib" >"$work/ready" &
  pid=$!
  tries=100
  while [ "$tries" -gt 0 ] && ! grep -q ready "$work/ready"; do
    tries=$((tries - 1))
    sleep 0.1
  done
  if ! grep -q ready "$work/ready"; then
    kill "$pid"
    die "memprobe never became ready"
  fi
  fp=$(footprint -f bytes "$pid" | awk '{ for (i = 1; i < NF; i++) if ($i == "Footprint:") { print $(i + 1); exit } }')
  mem=$(ps -o rss=,vsz= -p "$pid")
  kill "$pid"
  wait "$pid" 2>/dev/null
  # shellcheck disable=SC2086,SC2248 # intentional word splitting into rss and vsz
  set -- $mem
  printf 'mode=%s mib=%s footprint_bytes=%s rss_kib=%s vsz_kib=%s\n' "$mode" "$mib" "$fp" "$1" "$2"
}

priv_gate() {
  stock_path
  uid=$(id -u)
  if [ "$uid" -eq 0 ]; then
    echo uid=0
    return 0
  fi
  fs_out=$(fs_usage -t 1 2>&1)
  fs_rc=$?
  fs_msg=$(printf '%s\n' "$fs_out" | sed -n '1p')
  dt_out=$(dtrace -n 'BEGIN { exit(0); }' 2>&1)
  dt_rc=$?
  dt_msg=$(printf '%s\n' "$dt_out" | tail -n 1)
  printf 'uid=nonzero\nfs_usage_rc=%s\nfs_usage_msg=%s\n' "$fs_rc" "$fs_msg"
  printf 'dtrace_rc=%s\ndtrace_msg=%s\n' "$dt_rc" "$dt_msg"
}

log_roundtrip() {
  stock_path
  LC_ALL=C
  export LC_ALL
  sub="com.example.tde-lab.$$"
  for t in debug info default error fault; do
    /usr/bin/log emit --subsystem "$sub" --category types --type "$t" --public "tde-lab type-$t" || die "log emit $t failed"
  done
  tries=8
  out=
  while [ "$tries" -gt 0 ]; do
    out=$(/usr/bin/log show --last 2m --style compact --info --debug --predicate "subsystem == \"$sub\"" 2>/dev/null)
    case $out in
      *type-fault*) break ;;
      *) ;;
    esac
    tries=$((tries - 1))
    sleep 1
  done
  all=$(printf '%s\n' "$out" | awk 'NR > 1 && NF >= 3 { print $3 }' | sort -u | paste -sd' ' -)
  dflt=$(/usr/bin/log show --last 2m --style compact --predicate "subsystem == \"$sub\"" 2>/dev/null | awk 'NR > 1 && NF >= 3 { print $3 }' | sort -u | paste -sd' ' -)
  printf 'with_info_debug=%s\ndefault_view=%s\n' "$all" "$dflt"
}

utility_features() {
  stock_path
  work=${1:-}
  [ -d "$work" ] || die "usage: utility-features WORKDIR"
  printf 'x\n' >"$work/u.txt"
  if date -d @0 >/dev/null 2>&1; then echo date_d=yes; else echo date_d=no; fi
  if date -r 0 +%Y >/dev/null 2>&1; then echo date_r_epoch=yes; else echo date_r_epoch=no; fi
  if printf 'a\n' | grep -P a >/dev/null 2>&1; then echo grep_P=yes; else echo grep_P=no; fi
  if ps --sort=pid >/dev/null 2>&1; then echo ps_sort=yes; else echo ps_sort=no; fi
  if stat -c %s "$work/u.txt" >/dev/null 2>&1; then echo stat_c=yes; else echo stat_c=no; fi
  if stat -f %z "$work/u.txt" >/dev/null 2>&1; then echo stat_f=yes; else echo stat_f=no; fi
  if sed -i 's/x/y/' "$work/u.txt" >/dev/null 2>&1; then echo sed_i_bare=yes; else echo sed_i_bare=no; fi
  if sed -i '' 's/x/y/' "$work/u.txt" >/dev/null 2>&1; then echo sed_i_empty_suffix=yes; else echo sed_i_empty_suffix=no; fi
  if [ -x /usr/bin/timeout ]; then echo timeout=yes; else echo timeout=no; fi
}

# --- dispatch --------------------------------------------------------------------------------

mode=${1:-}
[ "$#" -gt 0 ] && shift
case $mode in
  platform)
    os=$(uname -s)
    if [ "$os" = Darwin ]; then echo darwin; else echo other; fi
    ;;
  vmstat-mib) vmstat_mib "${1:-}" ;;
  vmstat-rows) vmstat_rows "${1:-}" ;;
  top-sample) top_sample "${1:-}" "${2:-last}" ;;
  pressure-name) pressure_name "${1:-}" ;;
  boottime) boottime "${1:-}" "${2:-0}" ;;
  loadavg) loadavg "${1:-}" ;;
  tool-presence)
    need_darwin
    tool_presence
    ;;
  pagesize-check)
    need_darwin
    pagesize_check
    ;;
  memsize-check)
    need_darwin
    memsize_check
    ;;
  ps-stopped)
    need_darwin
    ps_stopped
    ;;
  sample-sleep)
    need_darwin
    sample_sleep "${1:-}"
    ;;
  footprint)
    need_darwin
    footprint_probe "${1:-}" "${2:-}" "${3:-}"
    ;;
  priv-gate)
    need_darwin
    priv_gate
    ;;
  log-roundtrip)
    need_darwin
    log_roundtrip
    ;;
  utility-features)
    need_darwin
    utility_features "${1:-}"
    ;;
  *) die "unknown mode: $mode" ;;
esac
