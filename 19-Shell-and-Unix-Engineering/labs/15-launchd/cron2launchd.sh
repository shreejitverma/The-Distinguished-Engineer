#!/bin/sh
# cron2launchd.sh [-n] 'MIN HOUR DOM MON DOW'
# Translate a five-field crontab(5) schedule into StartCalendarInterval dictionaries, one per line,
# as "Key=Value ..." text that mkplist.sh -c accepts. With -n print only how many dictionaries result.
# launchd has no lists, ranges or steps, so each of them is expanded into the cross product of
# its values; day-of-month and day-of-week stay separate dictionaries because both cron (when both
# fields are restricted) and launchd (when one dictionary holds both) fire on either match.
# Exit status: 0 translated, 2 usage or syntax error, 3 a schedule launchd cannot express.
count_only=0
if [ "${1:-}" = -n ]; then
  count_only=1
  shift
fi
if [ "$#" -ne 1 ]; then
  echo "usage: cron2launchd.sh [-n] 'MIN HOUR DOM MON DOW'" >&2
  exit 2
fi

awk -v spec="$1" -v count_only="$count_only" '
function fail(code, msg) {
  print "cron2launchd: " msg > "/dev/stderr"
  exit code
}

# expand(field, lo, hi, name): fill vals[1..nvals] with the sorted distinct values of one cron field.
function expand(field, lo, hi, name,    ntok, tok, i, t, a, b, step, range, v, seen, k) {
  nvals = 0
  split("", seen)
  ntok = split(field, tok, ",")
  for (i = 1; i <= ntok; i++) {
    t = tok[i]
    step = 1
    if (index(t, "/") > 0) {
      step = substr(t, index(t, "/") + 1)
      t = substr(t, 1, index(t, "/") - 1)
      if (step !~ /^[0-9]+$/ || step + 0 == 0) fail(2, name ": bad step in " field)
    }
    if (t == "*") {
      a = lo
      b = hi
    } else if (t ~ /^[0-9]+$/) {
      a = t + 0
      b = (index(tok[i], "/") > 0) ? hi : a
    } else if (t ~ /^[0-9]+-[0-9]+$/) {
      split(t, range, "-")
      a = range[1] + 0
      b = range[2] + 0
    } else {
      fail(2, name ": cannot parse \"" tok[i] "\" (only numbers, ranges, lists, steps)")
    }
    if (a < lo || b > hi || a > b) fail(2, name ": " tok[i] " outside " lo "-" hi)
    for (v = a; v <= b; v += step) {
      k = (name == "weekday" && v == 7) ? 0 : v
      seen[k] = 1
    }
  }
  for (v = lo; v <= hi; v++) if (v in seen) vals[++nvals] = v
}

# take(field, lo, hi, name, dst): expand a field into the array dst; dst[0] is the count, 0 meaning wildcard.
function take(field, lo, hi, name, dst,    n, i, full) {
  expand(field, lo, hi, name)
  n = nvals
  for (i = 1; i <= n; i++) dst[i] = vals[i]
  full = (name == "weekday") ? 7 : (hi - lo + 1)
  # a field that covers its whole range is a wildcard, except the day fields, whose literal "*" matters
  if (n == full && name != "dom" && name != "weekday") n = 0
  if (field == "*") n = 0
  dst[0] = n
}

function emit(m, h, d, w, mo,    line) {
  line = ""
  if (m != "") line = line "Minute=" m " "
  if (h != "") line = line "Hour=" h " "
  if (d != "") line = line "Day=" d " "
  if (w != "") line = line "Weekday=" w " "
  if (mo != "") line = line "Month=" mo " "
  sub(/ $/, "", line)
  total++
  if (!count_only) print line
}

# cross(dkey): emit minute x hour x (one day-part value) x month; dkey is "d", "w" or "" for none.
function cross(dkey, dn, dvals,    im, ih, id, io, mm, hh, dd, oo) {
  for (im = 0; im <= (M[0] ? M[0] - 1 : 0); im++) {
    mm = M[0] ? M[im + 1] : ""
    for (ih = 0; ih <= (H[0] ? H[0] - 1 : 0); ih++) {
      hh = H[0] ? H[ih + 1] : ""
      for (id = 0; id <= (dn ? dn - 1 : 0); id++) {
        dd = dn ? dvals[id + 1] : ""
        for (io = 0; io <= (O[0] ? O[0] - 1 : 0); io++) {
          oo = O[0] ? O[io + 1] : ""
          if (dkey == "w") emit(mm, hh, "", dd, oo)
          else emit(mm, hh, dd, "", oo)
        }
      }
    }
  }
}

BEGIN {
  n = split(spec, f, " ")
  if (n != 5) fail(2, "expected 5 fields, got " n)
  take(f[1], 0, 59, "minute", M)
  take(f[2], 0, 23, "hour", H)
  take(f[4], 1, 12, "month", O)
  dom_star = (f[3] == "*")
  dow_star = (f[5] == "*")
  if (substr(f[3], 1, 1) == "*" && !dom_star && !dow_star) fail(3, "a starred day-of-month step with a restricted day-of-week is an AND in some crons; launchd cannot express it")
  if (substr(f[5], 1, 1) == "*" && !dow_star && !dom_star) fail(3, "a starred day-of-week step with a restricted day-of-month is an AND in some crons; launchd cannot express it")
  if (dom_star && dow_star && !M[0] && !H[0] && !O[0]) fail(3, "every minute; use StartInterval 60 instead")
  total = 0
  if (dom_star && dow_star) {
    split("", none)
    cross("", 0, none)
  } else {
    if (!dom_star) { take(f[3], 1, 31, "dom", D); cross("d", D[0], D) }
    if (!dow_star) { take(f[5], 0, 7, "weekday", W); cross("w", W[0], W) }
  }
  if (count_only) print total
}
'
