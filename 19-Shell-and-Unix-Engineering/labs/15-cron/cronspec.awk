# cronspec.awk - model of the cronie crontab time-field parser and day matcher.
#
# Mirrors cronie master (542e92e, 2026-10-12) src/entry.c (load_entry, get_list, get_range,
# get_number) and src/cron.c (find_jobs).
# Variables: mode (expand|match|fires|jump), spec, min, hour, dom, mon, dow, diff.
# Exit status 2 means the spec is rejected, the way load_entry() rejects a crontab line.
# It models the five time fields only; it does not model the "~" random operator.

function die(msg) {
  printf "error: %s\n", msg > "/dev/stderr"
  exit 2
}

function has(f, v) {
  return ((f SUBSEP v) in SET)
}

# get_number: digits, or (for month and dow) a three-letter name, case-insensitive.
function get_number(tok, lo, kind,    names, n, i) {
  if (tok ~ /^[0-9]+$/) {
    if (length(tok) > 9) {
      return -1
    }
    return tok + 0
  }
  if (kind == "mon") {
    names = "jan feb mar apr may jun jul aug sep oct nov dec"
  } else if (kind == "dow") {
    names = "sun mon tue wed thu fri sat"
  } else {
    return -1
  }
  n = split(names, NAMES, " ")
  tok = tolower(tok)
  for (i = 1; i <= n; i++) {
    if (NAMES[i] == tok) {
      return i - 1 + lo
    }
  }
  return -1
}

# get_range: "*" ["/" step] | number | number "-" number ["/" step]
function parse_item(f, item, lo, hi, kind,    step, hasstep, n, rng, sstr, a, b, low_, high_, i, max) {
  step = 1
  hasstep = 0
  rng = item
  n = index(item, "/")
  if (n > 0) {
    rng = substr(item, 1, n - 1)
    sstr = substr(item, n + 1)
    if (sstr !~ /^[0-9]+$/ || length(sstr) > 9) {
      return 0
    }
    step = sstr + 0
    if (step == 0) {
      return 0
    }
    hasstep = 1
  }
  if (rng == "*") {
    low_ = lo
    high_ = hi
  } else {
    n = index(rng, "-")
    if (n > 0) {
      a = get_number(substr(rng, 1, n - 1), lo, kind)
      b = get_number(substr(rng, n + 1), lo, kind)
      if (a < 0 || b < 0) {
        return 0
      }
      low_ = a
      high_ = b
      if (low_ > high_ && high_ == 0 && hi == 7) {
        high_ = 7
      }
      if (low_ > high_) {
        return 0
      }
    } else {
      if (hasstep) {
        return 0
      }
      a = get_number(rng, lo, kind)
      if (a < 0) {
        return 0
      }
      low_ = a
      high_ = a
    }
  }
  if (low_ < lo || high_ > hi) {
    return 0
  }
  if (step > 1 && step > high_ - low_) {
    max = (high_ - low_ > 0) ? high_ - low_ : 1
    printf "warning: step size %d higher than possible maximum of %d\n", step, max > "/dev/stderr"
  }
  for (i = low_; i <= high_; i += step) {
    SET[f, i] = 1
  }
  return 1
}

function parse_field(f, txt, lo, hi, kind,    n, parts, i) {
  if (txt == "" || txt ~ /^,/ || txt ~ /,$/ || index(txt, ",,") > 0) {
    return 0
  }
  n = split(txt, parts, ",")
  for (i = 1; i <= n; i++) {
    if (!parse_item(f, parts[i], lo, hi, kind)) {
      return 0
    }
  }
  return 1
}

function setlist(f, lo, hi,    v, out) {
  out = ""
  for (v = lo; v <= hi; v++) {
    if (has(f, v)) {
      if (out != "") {
        out = out " "
      }
      out = out v
    }
  }
  return out
}

function load_spec(    n, F) {
  gsub(/^[ \t]+|[ \t]+$/, "", spec)
  if (spec == "@reboot") {
    REBOOT = 1
    return
  }
  if (spec == "@yearly" || spec == "@annually") {
    spec = "0 0 1 1 *"
  } else if (spec == "@monthly") {
    spec = "0 0 1 * *"
  } else if (spec == "@weekly") {
    spec = "0 0 * * 0"
  } else if (spec == "@daily" || spec == "@midnight") {
    spec = "0 0 * * *"
  } else if (spec == "@hourly") {
    spec = "0 * * * *"
  } else if (substr(spec, 1, 1) == "@") {
    die("bad time specifier")
  }
  n = split(spec, F, /[ \t]+/)
  if (n != 5) {
    die("need exactly five time fields, got " n)
  }
  if (!parse_field("min", F[1], 0, 59, "num")) die("bad minute")
  if (!parse_field("hour", F[2], 0, 23, "num")) die("bad hour")
  if (!parse_field("dom", F[3], 1, 31, "num")) die("bad day-of-month")
  if (!parse_field("mon", F[4], 1, 12, "mon")) die("bad month")
  if (!parse_field("dow", F[5], 0, 7, "dow")) die("bad day-of-week")
  # cronie records "the field starts with an asterisk", not "the field matches everything".
  DOM_STAR = (substr(F[3], 1, 1) == "*")
  DOW_STAR = (substr(F[5], 1, 1) == "*")
  # make sundays equivalent
  if (has("dow", 0) || has("dow", 7)) {
    SET["dow", 0] = 1
    SET["dow", 7] = 1
  }
}

# find_jobs: minute, hour and month must match; the two day fields combine with AND when either
# started with an asterisk, and with OR otherwise.
function is_now(m, h, d, mo, w,    day_ok) {
  if (REBOOT) {
    return 0
  }
  if (DOM_STAR || DOW_STAR) {
    day_ok = has("dom", d) && has("dow", w)
  } else {
    day_ok = has("dom", d) || has("dow", w)
  }
  return has("min", m) && has("hour", h) && has("mon", mo) && day_ok
}

# main-loop wakeup classification: timeDiff is the minutes between the wall clock and cron's
# virtual clock; 1 is the common case and is handled before the classification.
function jump_class(d) {
  if (d == 1) {
    return "normal"
  }
  if (d > 180 || d < -180) {
    return "large"
  }
  if (d > 5) {
    return "medium"
  }
  if (d > 0) {
    return "small"
  }
  return "negative"
}

BEGIN {
  if (mode == "jump") {
    print jump_class(diff + 0)
    exit 0
  }
  load_spec()
  if (mode == "expand") {
    if (REBOOT) {
      print "reboot"
      exit 0
    }
    print "minute: " setlist("min", 0, 59)
    print "hour: " setlist("hour", 0, 23)
    print "dom: " setlist("dom", 1, 31)
    print "month: " setlist("mon", 1, 12)
    print "dow: " setlist("dow", 0, 7)
    print "stars: dom=" DOM_STAR " dow=" DOW_STAR
  } else if (mode == "match") {
    hit = is_now(min + 0, hour + 0, dom + 0, mon + 0, dow + 0)
    print hit ? "match" : "nomatch"
  } else if (mode == "fires") {
    for (h = 0; h < 24; h++) {
      for (m = 0; m < 60; m++) {
        if (is_now(m, h, dom + 0, mon + 0, dow + 0)) {
          printf "%02d:%02d\n", h, m
        }
      }
    }
  } else {
    die("unknown mode " mode)
  }
  exit 0
}
