#!/bin/sh
# runbook: owner=netperf tested=2026-11-29 modes=check
# rbaudit: static audit of a directory of runbook scripts; it never executes them.
# Usage: rbaudit.sh DIR [--max-age DAYS] [--today YYYY-MM-DD]
# A runbook is DIR/*.sh. Its first five lines must hold a header such as:
#   # runbook: owner=NAME tested=YYYY-MM-DD modes=check,plan,apply
# One line is printed per runbook: NAME: ok, or NAME: PROBLEM[,PROBLEM...]
# with PROBLEM one of NOTEXEC, SYNTAX, NOHEADER, NOOWNER, NOCHECK, BADDATE, FUTURE, STALE.
# Exit status: 0 every runbook is ok, 1 some runbook has a problem, 2 usage error.
# Dates use calendar arithmetic in awk because date(1) differs between GNU and BSD.
LC_ALL=C
export LC_ALL
unset IFS

# Native zsh aborts on an unmatched glob; these scans allow an empty input set.
case ${ZSH_VERSION-} in
  '') ;;
  *) setopt NO_NOMATCH ;;
esac

usage() {
  printf 'usage: rbaudit.sh DIR [--max-age DAYS] [--today YYYY-MM-DD]\n' >&2
  exit 2
}

[ "$#" -ge 1 ] || usage
dir=$1
shift
max_age=90
today=
while [ "$#" -gt 0 ]; do
  case $1 in
    --max-age)
      [ "$#" -ge 2 ] || usage
      max_age=$2
      shift
      ;;
    --today)
      [ "$#" -ge 2 ] || usage
      today=$2
      shift
      ;;
    *) usage ;;
  esac
  shift
done
case $max_age in
  '' | *[!0-9]*) usage ;;
  *) ;;
esac
[ -d "$dir" ] || usage
[ -n "$today" ] || today=$(date +%Y-%m-%d)

# jdn DATE: print "bad" for an impossible or malformed date, else its Julian day number.
jdn() {
  ${RBAUDIT_AWK:-awk} -v d="$1" '
    function dim(y, m) {
      if (m == 2) return (y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)) ? 29 : 28
      if (m == 4 || m == 6 || m == 9 || m == 11) return 30
      return 31
    }
    BEGIN {
      if (d !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/) { print "bad"; exit 0 }
      y = substr(d, 1, 4) + 0; m = substr(d, 6, 2) + 0; dd = substr(d, 9, 2) + 0
      if (m < 1 || m > 12 || dd < 1 || dd > dim(y, m)) { print "bad"; exit 0 }
      a = int((14 - m) / 12)
      y = y + 4800 - a
      m = m + 12 * a - 3
      print dd + int((153 * m + 2) / 5) + 365 * y + int(y / 4) - int(y / 100) + int(y / 400) - 32045
    }'
}

today_n=$(jdn "$today")
if [ "$today_n" = bad ]; then usage; fi

# field KEY: print the value of KEY=value in the header line.
field() {
  printf '%s\n' "$header" | sed -n "s/.* $1=\\([^ ]*\\).*/\\1/p"
}

audit_rc=0
for f in "$dir"/*.sh; do
  [ -f "$f" ] || continue
  name=${f##*/}
  problems=
  [ -x "$f" ] || problems="$problems,NOTEXEC"
  sh -n "$f" >/dev/null 2>&1 || problems="$problems,SYNTAX"
  header=$(awk '/^# runbook:/ { print } NR == 5 { exit }' "$f") || header=
  if [ -z "$header" ]; then
    problems="$problems,NOHEADER"
  else
    owner=$(field owner)
    tested=$(field tested)
    modes=$(field modes)
    [ -n "$owner" ] || problems="$problems,NOOWNER"
    case ,$modes, in
      *,check,*) ;;
      *) problems="$problems,NOCHECK" ;;
    esac
    tested_n=$(jdn "$tested")
    if [ "$tested_n" = bad ]; then
      problems="$problems,BADDATE"
    else
      age=$((today_n - tested_n))
      if [ "$age" -lt 0 ]; then
        problems="$problems,FUTURE"
      elif [ "$age" -gt "$max_age" ]; then
        problems="$problems,STALE"
      fi
    fi
  fi
  if [ -z "$problems" ]; then
    printf '%s: ok\n' "$name"
  else
    printf '%s: %s\n' "$name" "${problems#,}"
    audit_rc=1
  fi
done
exit "$audit_rc"
