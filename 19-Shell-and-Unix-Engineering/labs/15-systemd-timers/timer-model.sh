#!/bin/sh
# timer-model: an executable model of the arithmetic inside systemd timer units.
# It models three pieces of systemd source: calendar_spec_next_usec() (src/shared/calendarspec.c),
# the persistent-timer start path (timer_start() in src/core/timer.c), and sleep_between()
# (src/libsystemd/sd-event/sd-event.c). It also ports parse_time() (src/basic/time-util.c).
# It is a model: UTC only, whole seconds, no "~", no fractional seconds, no DST.
#
# Usage:
#   timer-model.sh epoch 'YYYY-MM-DD HH:MM:SS'          UTC date to epoch seconds
#   timer-model.sh format EPOCH                          epoch seconds to 'Www YYYY-MM-DD HH:MM:SS'
#   timer-model.sh shorthand NAME                        the normalized form of daily, weekly, ...
#   timer-model.sh next 'SPEC' EPOCH                     first elapse strictly after EPOCH
#   timer-model.sh span 'SPAN'                           a systemd time span in microseconds
#   timer-model.sh sleep-between A B PERTURB             wake-up chosen inside the window [A,B] (usec)
#   timer-model.sh catchup 'SPEC' STAMP NOW              what a Persistent= timer does at start
#                                                        (STAMP is an epoch or the word none)
# AWK selects the awk implementation (default awk).
mode=${1-}
[ "$#" -ge 1 ] || {
  echo "usage: timer-model.sh epoch|format|shorthand|next|span|sleep-between|catchup ARGS" >&2
  exit 2
}
shift
exec "${AWK:-awk}" -v mode="${mode}" -v a1="${1-}" -v a2="${2-}" -v a3="${3-}" '
function die(msg) {
  print "timer-model.sh: " msg > "/dev/stderr"
  failed = 1
  exit 2
}
function floor(x) { return (x >= 0 || x == int(x)) ? int(x) : int(x) - 1 }
function days_from_civil(y, m, d,   era, yoe, doy, doe) {
  if (m <= 2) y -= 1
  era = floor(y / 400)
  yoe = y - era * 400
  doy = floor((153 * (m + (m > 2 ? -3 : 9)) + 2) / 5) + d - 1
  doe = yoe * 365 + floor(yoe / 4) - floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
}
function civil_from_days(z,   era, doe, yoe, doy, mp) {
  z += 719468
  era = floor(z / 146097)
  doe = z - era * 146097
  yoe = floor((doe - floor(doe / 1460) + floor(doe / 36524) - floor(doe / 146096)) / 365)
  CY = yoe + era * 400
  doy = doe - (365 * yoe + floor(yoe / 4) - floor(yoe / 100))
  mp = floor((5 * doy + 2) / 153)
  CD = doy - floor((153 * mp + 2) / 5) + 1
  CM = mp + (mp < 10 ? 3 : -9)
  if (CM <= 2) CY += 1
}
function fmt(e,   d, s) {
  d = floor(e / 86400)
  s = e - d * 86400
  civil_from_days(d)
  return sprintf("%s %04d-%02d-%02d %02d:%02d:%02d", WN[(d + 3) % 7 + 1], CY, CM, CD, floor(s / 3600), floor((s % 3600) / 60), s % 60)
}
function wd_index(name,   l, i) {
  l = tolower(name)
  for (i = 1; i <= 7; i++) if (l == ab[i] || l == fl[i]) return i - 1
  return -1
}
function parse_weekdays(s,   n, items, i, p, a, b, k) {
  for (k = 0; k < 7; k++) WD[k] = 0
  n = split(s, items, ",")
  for (i = 1; i <= n; i++) {
    if (items[i] == "") continue
    p = index(items[i], "..")
    if (p) {
      a = wd_index(substr(items[i], 1, p - 1)); b = wd_index(substr(items[i], p + 2))
      if (a < 0 || b < 0 || a > b) return 0
      for (k = a; k <= b; k++) WD[k] = 1
    } else {
      a = wd_index(items[i])
      if (a < 0) return 0
      WD[a] = 1
    }
  }
  return 1
}
# parse_field: fill set[lo..hi] from a comma list of VALUE, A..B, *, each with an optional /STEP.
function parse_field(s, lo, hi, set,   n, items, i, it, step, a, b, k, np, parts, p, hasstep) {
  for (k = lo; k <= hi; k++) set[k] = 0
  n = split(s, items, ",")
  for (i = 1; i <= n; i++) {
    it = items[i]; step = 1; hasstep = 0
    if (index(it, "/")) {
      np = split(it, parts, "/")
      if (np != 2 || parts[2] !~ /^[0-9]+$/ || parts[2] + 0 < 1) return 0
      it = parts[1]; step = parts[2] + 0; hasstep = 1
    }
    if (it == "*") { a = lo; b = hi }
    else if (index(it, "..")) {
      p = index(it, "..")
      a = substr(it, 1, p - 1); b = substr(it, p + 2)
      if (a !~ /^[0-9]+$/ || b !~ /^[0-9]+$/) return 0
      a += 0; b += 0
    } else {
      if (it !~ /^[0-9]+$/) return 0
      a = it + 0; b = hasstep ? hi : a
    }
    if (a < lo || b > hi || a > b) return 0
    for (k = a; k <= b; k += step) set[k] = 1
  }
  return 1
}
function parse_spec(spec,   t, nt, toks, i, tok, hasd, hast, hasw, nd, dp, np, tp) {
  t = spec
  if (tolower(t) in SH) t = SH[tolower(t)]
  nt = split(t, toks, " ")
  if (nt == 0) return 0
  hasd = hast = hasw = 0
  parse_weekdays("mon..sun")
  parse_field("*", 1970, 2199, YR); parse_field("*", 1, 12, MO); parse_field("*", 1, 31, DY)
  parse_field("0", 0, 23, HR); parse_field("0", 0, 59, MI); parse_field("0", 0, 59, SE)
  for (i = 1; i <= nt; i++) {
    tok = toks[i]
    if (tok == "UTC") continue
    if (tok ~ /^[A-Za-z]/) {
      if (hasw++ || !parse_weekdays(tok)) return 0
    } else if (index(tok, ":")) {
      if (hast++) return 0
      np = split(tok, tp, ":")
      if (np < 2 || np > 3) return 0
      if (!parse_field(tp[1], 0, 23, HR) || !parse_field(tp[2], 0, 59, MI)) return 0
      if (np == 3 && !parse_field(tp[3], 0, 59, SE)) return 0
    } else if (index(tok, "-")) {
      if (hasd++) return 0
      nd = split(tok, dp, "-")
      if (nd == 3) {
        if (!parse_field(dp[1], 1970, 2199, YR) || !parse_field(dp[2], 1, 12, MO) || !parse_field(dp[3], 1, 31, DY)) return 0
      } else if (nd == 2) {
        if (!parse_field(dp[1], 1, 12, MO) || !parse_field(dp[2], 1, 31, DY)) return 0
      } else return 0
    } else return 0
  }
  return 1
}
# next_after: first elapse strictly after t0, or -1 when none exists within 11000 days.
function next_after(t0,   s, d0, secs, d, wd, h, m, sc, ts) {
  s = t0 + 1
  d0 = floor(s / 86400); secs = s - d0 * 86400
  for (d = d0; d < d0 + 11000; d++) {
    civil_from_days(d)
    if (!(CY in YR) || !YR[CY] || !MO[CM] || !DY[CD]) continue
    wd = (d + 3) % 7
    if (!WD[wd]) continue
    for (h = 0; h <= 23; h++) {
      if (!HR[h]) continue
      for (m = 0; m <= 59; m++) {
        if (!MI[m]) continue
        for (sc = 0; sc <= 59; sc++) {
          if (!SE[sc]) continue
          ts = h * 3600 + m * 60 + sc
          if (d == d0 && ts < secs) continue
          return d * 86400 + ts
        }
      }
    }
  }
  return -1
}
# sleep_between: a line-for-line port of sleep_between() in sd-event.c (all values in microseconds).
function sleep_between(a, b, perturb,   c, MIN, TEN, SEC, Q) {
  MIN = 60000000; TEN = 10000000; SEC = 1000000; Q = 250000
  if (a <= 0) return 0
  if (b <= a + 1) return a
  c = floor(b / MIN) * MIN + perturb
  if (c >= b) { if (c < MIN) return b; c -= MIN }
  if (c >= a) return c
  c = floor(b / TEN) * TEN + (perturb % TEN)
  if (c >= b) { if (c < TEN) return b; c -= TEN }
  if (c >= a) return c
  c = floor(b / SEC) * SEC + (perturb % SEC)
  if (c >= b) { if (c < SEC) return b; c -= SEC }
  if (c >= a) return c
  c = floor(b / Q) * Q + (perturb % Q)
  if (c >= b) { if (c < Q) return b; c -= Q }
  if (c >= a) return c
  return b
}
# parse_span: a port of parse_time() with default unit seconds. The suffix table keeps the order of
# extract_multiplier() in time-util.c because the first matching prefix wins ("ms" before "m").
function parse_span(t,   p, n, num, frac, rest, k, mult, sfx, i, total, m, d, pos2, matched, any) {
  p = t; total = 0; any = 0
  for (;;) {
    sub(/^[ \t]+/, "", p)
    if (p == "") { if (!any) return -1; break }
    if (p !~ /^[0-9]/) return -1
    match(p, /^[0-9]+/); num = substr(p, 1, RLENGTH) + 0; p = substr(p, RLENGTH + 1)
    frac = ""
    if (substr(p, 1, 1) == ".") {
      p = substr(p, 2)
      if (!match(p, /^[0-9]+/)) return -1
      frac = substr(p, 1, RLENGTH); p = substr(p, RLENGTH + 1)
    }
    rest = p; sub(/^[ \t]+/, "", rest)
    mult = 1000000; matched = 0
    for (i = 1; i <= NS; i++) {
      sfx = SFX[i]
      if (substr(rest, 1, length(sfx)) == sfx) { mult = MUL[i]; rest = substr(rest, length(sfx) + 1); matched = 1; break }
    }
    if (!matched && rest == p && rest != "") return -1
    total += num * mult
    m = int(mult / 10)
    for (k = 1; k <= length(frac); k++) {
      total += substr(frac, k, 1) * m
      m = int(m / 10)
    }
    p = rest; any = 1
  }
  return total
}
BEGIN {
  split("mon tue wed thu fri sat sun", ab, " ")
  split("monday tuesday wednesday thursday friday saturday sunday", fl, " ")
  split("Mon Tue Wed Thu Fri Sat Sun", WN, " ")
  SH["minutely"] = "*-*-* *:*:00"; SH["hourly"] = "*-*-* *:00:00"; SH["daily"] = "*-*-* 00:00:00"
  SH["monthly"] = "*-*-01 00:00:00"; SH["weekly"] = "Mon *-*-* 00:00:00"; SH["yearly"] = "*-01-01 00:00:00"
  SH["annually"] = "*-01-01 00:00:00"; SH["quarterly"] = "*-01,04,07,10-01 00:00:00"
  SH["semiannually"] = "*-01,07-01 00:00:00"
  NS = split("seconds second sec s minutes minute min months month M msec ms m hours hour hr h days day d weeks week w years year y usec us", SFX, " ")
  split("1000000 1000000 1000000 1000000 60000000 60000000 60000000 2629800000000 2629800000000 2629800000000 1000 1000 60000000 3600000000 3600000000 3600000000 3600000000 86400000000 86400000000 86400000000 604800000000 604800000000 604800000000 31557600000000 31557600000000 31557600000000 1 1", MUL, " ")
  if (mode == "epoch") {
    if (a1 !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9]$/) die("bad timestamp: " a1)
    printf "%.0f\n", days_from_civil(substr(a1, 1, 4) + 0, substr(a1, 6, 2) + 0, substr(a1, 9, 2) + 0) * 86400 + substr(a1, 12, 2) * 3600 + substr(a1, 15, 2) * 60 + substr(a1, 18, 2)
  } else if (mode == "format") {
    if (a1 !~ /^[0-9]+$/) die("bad epoch: " a1)
    print fmt(a1 + 0)
  } else if (mode == "shorthand") {
    if (!(tolower(a1) in SH)) die("unknown shorthand: " a1)
    print SH[tolower(a1)]
  } else if (mode == "next") {
    if (a2 !~ /^[0-9]+$/) die("bad epoch: " a2)
    if (!parse_spec(a1)) die("cannot parse calendar spec: " a1)
    n = next_after(a2 + 0)
    if (n < 0) die("never elapses: " a1)
    printf "%.0f %s\n", n, fmt(n)
  } else if (mode == "span") {
    if (a1 == "infinity") { print "infinity"; exit 0 }
    n = parse_span(a1)
    if (n < 0) die("bad time span: " a1)
    printf "%.0f\n", n
  } else if (mode == "sleep-between") {
    if (a1 !~ /^[0-9]+$/ || a2 !~ /^[0-9]+$/ || a3 !~ /^[0-9]+$/) die("sleep-between needs three integers")
    if (a1 + 0 > a2 + 0) die("window start is after its end")
    printf "%.0f\n", sleep_between(a1 + 0, a2 + 0, a3 + 0)
  } else if (mode == "catchup") {
    stamp = ""; now = ""
    stamp = a2; now = a3
    if (now !~ /^[0-9]+$/ || (stamp != "none" && stamp !~ /^[0-9]+$/)) die("catchup needs STAMP (epoch or none) and NOW (epoch)")
    if (!parse_spec(a1)) die("cannot parse calendar spec: " a1)
    if (stamp == "none") {
      n = next_after(now + 0); printf "stamp-created wait next=%s\n", fmt(n)
    } else if (stamp + 0 > now + 0) {
      n = next_after(now + 0); printf "future-stamp-ignored wait next=%s\n", fmt(n)
    } else {
      n = next_after(stamp + 0)
      if (n >= 0 && n <= now + 0) { printf "fire next=%s\n", fmt(next_after(now + 0)) }
      else printf "wait next=%s\n", fmt(n)
    }
  } else die("unknown mode: " mode)
  exit 0
}
'
