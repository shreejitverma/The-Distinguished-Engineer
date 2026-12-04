#!/bin/sh
# shellcheck disable=SC2016 # single-quoted text in this file is awk source, not shell
# sixty.sh - header-driven parsers and a bounded capture for the sixty-second Linux analysis.
#
# usage: sixty.sh MODE ARGS...
#   capture OUTDIR [SECONDS]      run the ten checklist commands, bounded, into OUTDIR
#   table WANT FILE               rows of the columns named in WANT (header-driven)
#   loadavg FILE [NCPU]           parse /proc/loadavg text
#   ewma [TICKS [ACTIVE [START]]] replay the kernel's fixed-point load average
#   vmstat FILE NCPU [SKIP]       run-queue and swap verdicts per vmstat sample
#   iostat FILE [UTIL [QUEUE]]    per-device verdicts per iostat report
#   meminfo FILE                  free(1)-style summary from /proc/meminfo text
#   psi FILE [THRESHOLD]          parse one /proc/pressure/* file
#   dmesg FILE                    tag the high-signal kernel messages
#   parse-uptime                  load averages from uptime(1) text on stdin
#   live                          load averages of this machine
#
# SIXTY_AWK names the awk to use (default awk); it may be a command plus arguments.
# SIXTY_PATH is the PATH that capture searches for the diagnostic tools (default PATH).

AWK=${SIXTY_AWK:-awk}

# run_awk ARG...: run SIXTY_AWK with ARG...; SIXTY_AWK may be a command plus arguments, for example
# "busybox awk", so it is split as shell words by eval: an unquoted $AWK would rely on field
# splitting, which native zsh does not do.
run_awk() {
  eval "$AWK"' "$@"'
}

die() {
  printf 'sixty.sh: %s\n' "$*" >&2
  exit 2
}

need_file() {
  if [ ! -f "$1" ] || [ ! -r "$1" ]; then
    die "cannot read $1"
  fi
}

# table WANT FILE: WANT is a comma list of column names; "a|b" accepts either name for one column.
# A line is a header when it holds a field equal to every wanted name; later lines with the same
# field count are rows. Rows print as: report=R row=K key=FIRST-FIELD name=value ...
table() {
  run_awk -v want="$1" '
    BEGIN { n = split(want, slot, ",") }
    {
      ok = 1
      for (i = 1; i <= n; i++) {
        na = split(slot[i], alt, "|")
        found = 0
        for (a = 1; a <= na && !found; a++) {
          for (j = 1; j <= NF; j++) {
            if ($j == alt[a]) { found = j; break }
          }
        }
        if (!found) { ok = 0; break }
        tmp[i] = found
      }
      if (ok) {
        report++
        hn = NF
        for (i = 1; i <= n; i++) {
          col[i] = tmp[i]
          split(slot[i], alt, "|")
          name[i] = alt[1]
        }
        next
      }
      if (!report || NF != hn) next
      line = "report=" report " row=" (row + 1) " key=" $1
      good = 1
      for (i = 1; i <= n; i++) {
        if ($(col[i]) !~ /^[0-9]+(\.[0-9]+)?$/) { good = 0; break }
        line = line " " name[i] "=" $(col[i])
      }
      if (good) {
        row++
        print line
      } else {
        print "skipped report=" report " key=" $1 " reason=non-numeric"
      }
    }' "$2"
}

loadavg_report() {
  need_file "$1"
  run_awk -v ncpu="${2:-0}" '
    NR == 1 {
      split($4, rq, "/")
      load1 = $1 + 0; load15 = $3 + 0
      trend = "flat"
      if (load1 > load15) trend = "rising"
      if (load1 < load15) trend = "falling"
      printf "load1=%s load5=%s load15=%s running=%s threads=%s lastpid=%s trend=%s", $1, $2, $3, rq[1], rq[2], $5, trend
      if (ncpu + 0 > 0) printf " per_cpu1=%.2f", load1 / ncpu
      printf "\n"
    }' "$1"
}

# ewma: the kernel's calc_load() in fixed point (FSHIFT 11), one step per 5 seconds.
ewma_replay() {
  run_awk -v ticks="${1:-12}" -v active="${2:-10}" -v start="${3:-0}" '
    BEGIN {
      one = 2048
      period[1] = 60; period[2] = 300; period[3] = 900
      for (w = 1; w <= 3; w++) {
        ex[w] = int(one * exp(-5 / period[w]) + 0.5)
        load[w] = int(start * one + 0.5)
      }
      act = int(active * one + 0.5)
      for (t = 1; t <= ticks; t++) {
        for (w = 1; w <= 3; w++) {
          nl = load[w] * ex[w] + act * (one - ex[w])
          if (act >= load[w]) nl += one - 1
          load[w] = int(nl / one)
        }
      }
      printf "exp=%d,%d,%d", ex[1], ex[2], ex[3]
      for (w = 1; w <= 3; w++) {
        shown = load[w] + int(one / 200)
        printf " load%d=%d.%02d", (w == 1 ? 1 : (w == 2 ? 5 : 15)), int(shown / one), int((shown % one) * 100 / one)
      }
      printf "\n"
    }'
}

vmstat_report() {
  need_file "$1"
  case ${2-} in
    '' | *[!0-9]* | 0) die "vmstat needs a positive NCPU" ;;
    *) ;;
  esac
  table 'r,b,si,so,wa' "$1" | run_awk -v ncpu="$2" -v skip="${3:-1}" '
    function load(   k, eq) {
      split("", v)
      for (k = 1; k <= NF; k++) {
        eq = index($k, "=")
        v[substr($k, 1, eq - 1)] = substr($k, eq + 1)
      }
    }
    $1 == "skipped" { print; next }
    {
      load()
      if (v["row"] + 0 <= skip + 0) next
      printf "sample=%d r=%s cpus=%s runq_saturated=%s swapping=%s blocked=%s iowait=%s\n", v["row"] - skip, v["r"], ncpu, (v["r"] + 0 > ncpu + 0 ? "yes" : "no"), (v["si"] + v["so"] > 0 ? "yes" : "no"), v["b"], v["wa"]
    }'
}

iostat_report() {
  need_file "$1"
  table 'aqu-sz|avgqu-sz,%util' "$1" | run_awk -v ulim="${2:-60}" -v qlim="${3:-1}" '
    function load(   k, eq) {
      split("", v)
      for (k = 1; k <= NF; k++) {
        eq = index($k, "=")
        v[substr($k, 1, eq - 1)] = substr($k, eq + 1)
      }
    }
    $1 == "skipped" { print; next }
    {
      load()
      if (v["report"] + 0 < 2) next
      printf "report=%s dev=%s aqu_sz=%s util=%s queue_gt_%s=%s util_ge_%s=%s\n", v["report"], v["key"], v["aqu-sz"], v["%util"], qlim, (v["aqu-sz"] + 0 > qlim + 0 ? "yes" : "no"), ulim, (v["%util"] + 0 >= ulim + 0 ? "yes" : "no")
    }'
}

meminfo_report() {
  need_file "$1"
  run_awk '
    {
      key = $1
      sub(/:$/, "", key)
      val[key] = $2 + 0
      seen[key] = 1
    }
    END {
      if (!("MemTotal" in seen)) { print "error: no MemTotal"; exit 1 }
      total = val["MemTotal"]; free = val["MemFree"]
      src = "MemAvailable"
      avail = val["MemAvailable"]
      if (!("MemAvailable" in seen)) { avail = free; src = "MemFree-fallback" }
      else if (avail > total) { avail = free; src = "MemFree-clamped" }
      used = total - avail
      if (used < 0) used = total - free
      printf "total_kb=%d free_kb=%d available_kb=%d used_kb=%d avail_pct=%.1f source=%s swap_total_kb=%d swap_used_kb=%d\n", total, free, avail, used, 100 * avail / total, src, val["SwapTotal"], val["SwapTotal"] - val["SwapFree"]
    }' "$1"
}

psi_report() {
  need_file "$1"
  run_awk -v thresh="${2:-10}" '
    {
      if (($1 != "some" && $1 != "full") || NF != 5) { print "error: not a pressure line: " $0; bad = 1; next }
      out = "kind=" $1
      for (i = 2; i <= 5; i++) {
        eq = index($i, "=")
        k = substr($i, 1, eq - 1); x = substr($i, eq + 1)
        if (k == "total") k = "total_us"
        out = out " " k "=" x
        if (k == "avg10") hot = (x + 0 >= thresh + 0 ? "yes" : "no")
      }
      print out " hot=" hot
    }
    END { exit bad }' "$1"
}

dmesg_report() {
  need_file "$1"
  run_awk '
    function tag(cat) { printf "%s\t%s\n", cat, $0; matched++ }
    { scanned++ }
    /invoked oom-killer/ { tag("oom-invoked"); next }
    /Out of memory:|Memory cgroup out of memory:/ { tag("oom-kill"); next }
    /Possible SYN flooding/ { tag("syn-flood"); next }
    /blocked( in I\/O wait)? for more than [0-9]+ seconds/ { tag("hung-task"); next }
    /nf_conntrack: table full/ { tag("conntrack-full"); next }
    END { printf "scanned=%d matched=%d\n", scanned, matched }' "$1"
}

parse_uptime() {
  run_awk '
    {
      line = $0
      if (!match(line, /load averages?: /)) next
      rest = substr(line, RSTART + RLENGTH)
      gsub(/, /, " ", rest)
      n = split(rest, f, " ")
      if (n != 3) { bad = 1; next }
      for (i = 1; i <= 3; i++) if (f[i] !~ /^[0-9]+\.[0-9]+$/) bad = 1
      if (!bad) { print f[1], f[2], f[3]; done = 1 }
    }
    END {
      if (!done) { print "error: cannot parse load averages" > "/dev/stderr"; exit 1 }
    }'
}

live_load() {
  if [ -r /proc/loadavg ]; then
    run_awk 'NR == 1 { print $1, $2, $3 }' /proc/loadavg
  elif v=$(sysctl -n vm.loadavg 2>/dev/null) && [ -n "$v" ]; then
    printf '%s\n' "$v" | tr -d '{}' | run_awk '{ print $1, $2, $3 }'
  else
    LC_ALL=C uptime | parse_uptime
  fi
}

# step NN NAME TOOL ARGS...: run one checklist command into OUTDIR; counts go to ok, missing, failed.
step() {
  num=$1 name=$2 tool=$3
  shift 3
  path=$(
    PATH=${SIXTY_PATH:-$PATH}
    command -v "$tool"
  ) || path=''
  case $path in
    /*) ;;
    *)
      printf '%s %s MISSING\n' "$num" "$name"
      missing=$((missing + 1))
      return 0
      ;;
  esac
  "$path" "$@" >"$outdir/$num-$name.out" 2>&1
  rc=$?
  if [ "$rc" -eq 0 ]; then
    ok=$((ok + 1))
  else
    failed=$((failed + 1))
  fi
  printf '%s %s status=%s file=%s\n' "$num" "$name" "$rc" "$outdir/$num-$name.out"
}

capture() {
  outdir=${1-}
  n=${2:-5}
  [ -n "$outdir" ] || die "capture needs OUTDIR"
  case $n in
    '' | *[!0-9]* | 0) die "SECONDS must be a positive integer" ;;
    *) ;;
  esac
  if [ "${#n}" -gt 2 ] || [ "$n" -gt 60 ]; then
    die "SECONDS must be at most 60"
  fi
  mkdir -p "$outdir" || die "cannot create $outdir"
  ok=0 missing=0 failed=0
  step 01 uptime uptime
  step 02 dmesg dmesg
  step 03 vmstat vmstat 1 "$n"
  step 04 mpstat mpstat -P ALL 1 "$n"
  step 05 pidstat pidstat 1 "$n"
  step 06 iostat iostat -xz 1 "$n"
  step 07 free free -m
  step 08 sar-dev sar -n DEV 1 "$n"
  step 09 sar-tcp sar -n TCP,ETCP 1 "$n"
  step 10 top top -b -n 1
  printf 'done ok=%s missing=%s failed=%s\n' "$ok" "$missing" "$failed"
  [ $((missing + failed)) -eq 0 ]
}

mode=${1-}
[ "$#" -gt 0 ] && shift
case $mode in
  capture) capture "$@" ;;
  table)
    [ "$#" -eq 2 ] || die "table WANT FILE"
    need_file "$2"
    table "$1" "$2"
    ;;
  loadavg)
    [ "$#" -ge 1 ] || die "loadavg FILE [NCPU]"
    loadavg_report "$@"
    ;;
  ewma) ewma_replay "$@" ;;
  vmstat)
    [ "$#" -ge 2 ] || die "vmstat FILE NCPU [SKIP]"
    vmstat_report "$@"
    ;;
  iostat)
    [ "$#" -ge 1 ] || die "iostat FILE [UTIL [QUEUE]]"
    iostat_report "$@"
    ;;
  meminfo)
    [ "$#" -eq 1 ] || die "meminfo FILE"
    meminfo_report "$1"
    ;;
  psi)
    [ "$#" -ge 1 ] || die "psi FILE [THRESHOLD]"
    psi_report "$@"
    ;;
  dmesg)
    [ "$#" -eq 1 ] || die "dmesg FILE"
    dmesg_report "$1"
    ;;
  parse-uptime) parse_uptime ;;
  live) live_load ;;
  *) die "unknown mode '$mode'" ;;
esac
