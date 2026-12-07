#!/bin/sh
# kstat.sh: recompute the vmstat, mpstat and iostat columns from two snapshots of the Linux counter files.
#
# A snapshot is a directory holding copies of /proc/stat, /proc/vmstat, /proc/meminfo, /proc/diskstats
# and /proc/uptime under the names stat, vmstat, meminfo, diskstats and uptime.
# PREV may be "-" for the since-boot report, which every tool prints first.
#
# Usage:
#   kstat.sh snap DIR                          copy the live files into DIR (Linux only; exit 3 elsewhere)
#   kstat.sh vmstat PREV CURR SECS [PAGE_KB]   the 18 vmstat columns (procps-ng 4.x arithmetic)
#   kstat.sh mpstat PREV CURR                  mpstat -P ALL: "all", then each CPU (sysstat arithmetic)
#   kstat.sh iostat-cpu PREV CURR              the iostat avg-cpu line (sysstat arithmetic)
#   kstat.sh iostat PREV CURR DEVICE           the iostat -x columns for one device (sysstat arithmetic)
#
# Simplifications against the real tools: a counter that moves backwards is clamped to 0 here, and
# procps' carry of negative idle time into the next sample is omitted. Layout is the lab's own.
set -u

usage() {
  {
    printf 'usage: kstat.sh snap DIR\n'
    printf '       kstat.sh vmstat PREV|- CURR SECS [PAGE_KB]\n'
    printf '       kstat.sh mpstat PREV|- CURR\n'
    printf '       kstat.sh iostat-cpu PREV|- CURR\n'
    printf '       kstat.sh iostat PREV|- CURR DEVICE\n'
  } >&2
  exit 64
}

# need DIR FILE...: fail loudly (status 2) when a snapshot file is missing, never read it as empty.
need() {
  need_dir=$1
  shift
  [ "$need_dir" != - ] || return 0
  for need_file in "$@"; do
    if [ ! -r "$need_dir/$need_file" ]; then
      printf 'kstat: cannot read %s/%s\n' "$need_dir" "$need_file" >&2
      exit 2
    fi
  done
}

# Shared awk helpers. Counters are read into arrays keyed by T, "p" for PREV and "c" for CURR.
AWKLIB='
function load_stat(dir, t,    file, line, n, f, i) {
  if (dir == "-") return
  file = dir "/stat"
  while ((getline line < file) > 0) {
    n = split(line, f, " ")
    if (f[1] ~ /^cpu[0-9]*$/) {
      for (i = 2; i <= 11; i++) cpu[t, f[1], i - 1] = (i <= n) ? f[i] + 0 : 0
    } else if (f[1] == "intr") {
      intr[t] = f[2] + 0
    } else if (f[1] == "ctxt") {
      ctxt[t] = f[2] + 0
    } else if (f[1] == "procs_running") {
      run[t] = f[2] + 0
    } else if (f[1] == "procs_blocked") {
      blk[t] = f[2] + 0
    }
  }
  close(file)
}
function load_kv(dir, name, t,    file, line, f, k) {
  if (dir == "-") return
  file = dir "/" name
  while ((getline line < file) > 0) {
    split(line, f, " ")
    k = f[1]
    sub(/:$/, "", k)
    kv[t, name, k] = f[2] + 0
  }
  close(file)
}
function load_disk(dir, t,    file, line, n, f, i) {
  if (dir == "-") return
  file = dir "/diskstats"
  while ((getline line < file) > 0) {
    n = split(line, f, " ")
    for (i = 1; i <= 17; i++) disk[t, f[3], i] = (i + 3 <= n) ? f[i + 3] + 0 : 0
    seen_dev[t, f[3]] = 1
  }
  close(file)
}
# centiseconds from the first field of /proc/uptime, read the way sysstat does: seconds * 100 + the two decimals
function uptime_cs(dir,    file, line, f, p) {
  if (dir == "-") return 0
  file = dir "/uptime"
  if ((getline line < file) <= 0) { close(file); return 0 }
  close(file)
  split(line, f, " ")
  split(f[1], p, ".")
  return p[1] * 100 + substr(p[2] "00", 1, 2)
}
function ll(v1, v2, itv) { return (v2 < v1) ? 0 : (v2 - v1) / itv * 100 }
function pos(v1, v2) { return (v2 > v1) ? v2 - v1 : 0 }
'

mode=${1-}
case $mode in
  snap)
    [ "$#" -eq 2 ] || usage
    if [ ! -r /proc/diskstats ] || [ ! -r /proc/stat ]; then
      printf 'kstat: no /proc/stat and /proc/diskstats here (not Linux)\n' >&2
      exit 3
    fi
    mkdir -p "$2" || exit 2
    for name in stat vmstat meminfo diskstats uptime; do
      cat "/proc/$name" >"$2/$name" || exit 2
    done
    ;;
  vmstat)
    { [ "$#" -eq 4 ] || [ "$#" -eq 5 ]; } || usage
    case $4 in '' | *[!0-9]* | 0)
      printf 'kstat: SECS must be a positive integer, got %s\n' "$4" >&2
      exit 64
      ;;
    *) ;;
    esac
    need "$2" stat vmstat
    need "$3" stat vmstat meminfo uptime
    awk -v prev="$2" -v curr="$3" -v secs="$4" -v pagekb="${5-4}" "$AWKLIB"'
  BEGIN {
    since = (prev == "-")
    load_stat(prev, "p"); load_stat(curr, "c")
    load_kv(prev, "vmstat", "p"); load_kv(curr, "vmstat", "c"); load_kv(curr, "meminfo", "c")
    upsec = uptime_cs(curr) / 100
    if (upsec == 0) upsec = 1
    for (i = 1; i <= 10; i++) d[i] = cpu["c", "cpu", i] - cpu["p", "cpu", i]
    use = d[1] + d[2]; sys = d[3] + d[6] + d[7]; idl = d[4]; iow = d[5]; sto = d[8]; gue = d[9] + d[10]
    if (idl < 0) idl = 0
    div = use + sys + idl + iow + sto
    if (div == 0) { div = 1; idl = 1 }
    half = int(div / 2)
    use = (use >= gue) ? use - gue : 0
    r = run["c"] > 0 ? run["c"] - 1 : 0
    swpd = (kv["c", "meminfo", "SwapFree"] < kv["c", "meminfo", "SwapTotal"]) ? kv["c", "meminfo", "SwapTotal"] - kv["c", "meminfo", "SwapFree"] : 0
    cache = kv["c", "meminfo", "Cached"] + kv["c", "meminfo", "SReclaimable"]
    si = rate((kv["c", "vmstat", "pswpin"] - kv["p", "vmstat", "pswpin"]) * pagekb)
    so = rate((kv["c", "vmstat", "pswpout"] - kv["p", "vmstat", "pswpout"]) * pagekb)
    bi = rate(kv["c", "vmstat", "pgpgin"] - kv["p", "vmstat", "pgpgin"])
    bo = rate(kv["c", "vmstat", "pgpgout"] - kv["p", "vmstat", "pgpgout"])
    inr = rate(intr["c"] - intr["p"])
    cs = rate(ctxt["c"] - ctxt["p"])
    print "r b swpd free buff cache si so bi bo in cs us sy id wa st gu"
    printf "%.0f %.0f %.0f %.0f %.0f %.0f %.0f %.0f %.0f %.0f %.0f %.0f %d %d %d %d %d %d\n", \
      r, blk["c"], swpd, kv["c", "meminfo", "MemFree"], kv["c", "meminfo", "Buffers"], cache, \
      si, so, bi, bo, inr, cs, \
      int((100 * use + half) / div), int((100 * sys + half) / div), int((100 * idl + half) / div), \
      int((100 * iow + half) / div), int((100 * sto + half) / div), int((100 * gue + half) / div)
  }
  # since boot procps truncates x / uptime; a later sample rounds half up over the nominal delay
  function rate(x) {
    if (x < 0) x = 0
    return since ? int(x / upsec) : int((x + int(secs / 2)) / secs)
  }
  '
    ;;
  mpstat)
    [ "$#" -eq 3 ] || usage
    need "$2" stat
    need "$3" stat
    awk -v prev="$2" -v curr="$3" "$AWKLIB"'
  BEGIN {
    load_stat(prev, "p"); load_stat(curr, "c")
    for (n = 0; (("c", "cpu" n, 1) in cpu); n++) {
      load_row("cpu" n)
      itv[n] = 0
      for (i = 1; i <= 8; i++) itv[n] += pos(P[i], C[i])
      for (i = 1; i <= 10; i++) { allp[i] += P[i]; allc[i] += C[i] }
      all_itv += itv[n]
    }
    printf "%-4s %7s %7s %7s %7s %7s %7s %7s %7s %7s %7s\n", "CPU", "%usr", "%nice", "%sys", "%iowait", "%irq", "%soft", "%steal", "%guest", "%gnice", "%idle"
    for (i = 1; i <= 10; i++) { P[i] = allp[i]; C[i] = allc[i] }
    row("all", all_itv)
    for (k = 0; k < n; k++) { load_row("cpu" k); row(k, itv[k]) }
  }
  function load_row(key,    i) {
    for (i = 1; i <= 10; i++) { P[i] = cpu["p", key, i]; C[i] = cpu["c", key, i] }
  }
  # a CPU with no ticks in the window is tickless: sysstat prints it as 100 percent idle
  function row(label, t) {
    if (t == 0) {
      printf "%-4s %7.2f %7.2f %7.2f %7.2f %7.2f %7.2f %7.2f %7.2f %7.2f %7.2f\n", label, 0, 0, 0, 0, 0, 0, 0, 0, 0, 100
      return
    }
    printf "%-4s %7.2f %7.2f %7.2f %7.2f %7.2f %7.2f %7.2f %7.2f %7.2f %7.2f\n", label, \
      ll(P[1] - P[9], C[1] - C[9], t), ll(P[2] - P[10], C[2] - C[10], t), ll(P[3], C[3], t), \
      ll(P[5], C[5], t), ll(P[6], C[6], t), ll(P[7], C[7], t), ll(P[8], C[8], t), \
      ll(P[9], C[9], t), ll(P[10], C[10], t), ll(P[4], C[4], t)
  }
  '
    ;;
  iostat-cpu)
    [ "$#" -eq 3 ] || usage
    need "$2" stat
    need "$3" stat
    awk -v prev="$2" -v curr="$3" "$AWKLIB"'
  BEGIN {
    load_stat(prev, "p"); load_stat(curr, "c")
    for (i = 1; i <= 10; i++) { P[i] = cpu["p", "cpu", i]; C[i] = cpu["c", "cpu", i] }
    # guest and guest_nice are already inside user and nice, so they are left out of the total
    tp = P[1] + P[2] + P[3] + P[4] + P[5] + P[6] + P[7] + P[8]
    tc = C[1] + C[2] + C[3] + C[4] + C[5] + C[6] + C[7] + C[8]
    t = tc - tp
    if (t <= 0) t = 1
    print "%user %nice %system %iowait %steal %idle"
    printf "%.2f %.2f %.2f %.2f %.2f %.2f\n", ll(P[1], C[1], t), ll(P[2], C[2], t), \
      ll(P[3] + P[6] + P[7], C[3] + C[6] + C[7], t), ll(P[5], C[5], t), ll(P[8], C[8], t), ll(P[4], C[4], t)
  }
  '
    ;;
  iostat)
    [ "$#" -eq 4 ] || usage
    need "$2" diskstats uptime
    need "$3" diskstats uptime
    awk -v prev="$2" -v curr="$3" -v dev="$4" "$AWKLIB"'
  BEGIN {
    load_disk(prev, "p"); load_disk(curr, "c")
    if (!(("c", dev) in seen_dev)) {
      printf "kstat: no device %s in %s/diskstats\n", dev, curr > "/dev/stderr"
      exit 2
    }
    itv = uptime_cs(curr) - uptime_cs(prev)
    if (itv <= 0) itv = 1
    for (k = 1; k <= 17; k++) { p[k] = disk["p", dev, k]; c[k] = disk["c", dev, k] }
    nr_p = p[1] + p[5] + p[12]; nr_c = c[1] + c[5] + c[12]
    util = (c[10] < p[10]) ? 0 : (c[10] - p[10]) / itv * 100 / 10
    await = (nr_c > nr_p) ? ((c[4] - p[4]) + (c[8] - p[8]) + (c[15] - p[15])) / (nr_c - nr_p) : 0
    areq = (nr_c > nr_p) ? ((c[3] - p[3]) + (c[7] - p[7]) + (c[14] - p[14])) / (nr_c - nr_p) / 2 : 0
    r_await = (c[1] > p[1]) ? (c[4] - p[4]) / (c[1] - p[1]) : 0
    rareq = (c[1] > p[1]) ? (c[3] - p[3]) / (c[1] - p[1]) / 2 : 0
    w_await = (c[5] > p[5]) ? (c[8] - p[8]) / (c[5] - p[5]) : 0
    wareq = (c[5] > p[5]) ? (c[7] - p[7]) / (c[5] - p[5]) / 2 : 0
    rrqm = ((c[2] - p[2]) + (c[1] - p[1]) > 0) ? (c[2] - p[2]) / ((c[2] - p[2]) + (c[1] - p[1])) * 100 : 0
    wrqm = ((c[6] - p[6]) + (c[5] - p[5]) > 0) ? (c[6] - p[6]) / ((c[6] - p[6]) + (c[5] - p[5])) * 100 : 0
    print "Device r/s rkB/s rrqm/s %rrqm r_await rareq-sz w/s wkB/s wrqm/s %wrqm w_await wareq-sz await areq-sz aqu-sz %util"
    printf "%s %.2f %.2f %.2f %.2f %.2f %.2f %.2f %.2f %.2f %.2f %.2f %.2f %.2f %.2f %.2f %.2f\n", dev, \
      ll(p[1], c[1], itv), ll(p[3], c[3], itv) / 2, ll(p[2], c[2], itv), rrqm, r_await, rareq, \
      ll(p[5], c[5], itv), ll(p[7], c[7], itv) / 2, ll(p[6], c[6], itv), wrqm, w_await, wareq, \
      await, areq, ll(p[11], c[11], itv) / 1000, util
  }
  '
    ;;
  *) usage ;;
esac
