#!/bin/sh
# stat-csv: turn `perf stat -x SEP` output into a tidy table and flag untrustworthy counts.
# Input columns follow print_counter_value_csv and print_running_csv in tools/perf/util/stat-display.c:
#   [time,]value,unit,event,run_time_ns,percent_running[,metric_value,metric_unit]
# Usage: stat-csv.sh [-s SEP] [-i] [FILE...]
#   -s SEP  field separator given to `perf stat -x` (default ",")
#   -i      the first column is the interval timestamp (`perf stat -I`)
# Output, tab separated: TIME EVENT VALUE PERCENT STATUS, then one derived ipc row per time.
#   STATUS is ok, scaled (percent running < 100: the count is an extrapolation),
#   not-counted, or not-supported. Exit 1 if any event was not counted or not supported,
#   2 on a malformed line.
sep=,
interval=0
while getopts s:i opt; do
  case $opt in
    s) sep=$OPTARG ;;
    i) interval=1 ;;
    *)
      printf 'usage: stat-csv.sh [-s SEP] [-i] [FILE...]\n' >&2
      exit 2
      ;;
  esac
done
shift $((OPTIND - 1))

awk -F "$sep" -v interval="$interval" '
BEGIN { bad = 0; malformed = 0; nt = 0 }
/^[ \t]*$/ || /^#/ { next }
{
  off = interval
  if (NF < 5 + off) {
    printf "stat-csv: malformed line %d: %s\n", NR, $0 > "/dev/stderr"
    malformed = 1
    next
  }
  time = interval ? $1 : "-"
  val = $(1 + off); ev = $(3 + off); pct = $(5 + off)
  status = "ok"
  if (val == "<not counted>") status = "not-counted"
  else if (val == "<not supported>") status = "not-supported"
  else if (pct + 0 < 100) status = "scaled"
  if (status == "not-counted" || status == "not-supported") bad = 1
  printf "%s\t%s\t%s\t%s\t%s\n", time, ev, val, pct, status
  if (!(time in tseen)) { tseen[time] = 1; order[++nt] = time }
  base = ev
  sub(/:.*/, "", base)
  if (base == "cycles" || base == "instructions") {
    v[time, base] = val
    st[time, base] = status
  }
}
END {
  for (i = 1; i <= nt; i++) {
    t = order[i]
    if (((t, "cycles") in v) && ((t, "instructions") in v)) {
      sc = st[t, "cycles"]; si = st[t, "instructions"]
      if ((sc == "ok" || sc == "scaled") && (si == "ok" || si == "scaled") && v[t, "cycles"] + 0 > 0) {
        s = (sc == "ok" && si == "ok") ? "ok" : "from-scaled"
        printf "%s\tipc\t%.2f\t-\t%s\n", t, v[t, "instructions"] / v[t, "cycles"], s
      }
    }
  }
  if (malformed) exit 2
  exit bad
}
' "$@"
