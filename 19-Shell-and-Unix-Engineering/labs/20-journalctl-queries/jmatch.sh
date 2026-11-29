#!/bin/sh
# A model of how journalctl combines matches, run over escaped records from export2rec.
# Usage: jmatch.sh [-u UNIT]... [-p LEVEL | -p FROM..TO] [MATCH | +]... < records
# Prints the MESSAGE of every record that satisfies the query, one per line.
#
# The model follows the match levels in sd_journal_add_match(3):
#   level 0 AND of groups (one per option: -u, -p, then the MATCH words)
#   level 1 OR of terms ("+" or a per-unit disjunction starts a new term)
#   level 2 AND of fields inside a term
#   level 3 OR of values of one field
# -u expands the way add_matches_for_unit_full() in systemd v262.2 src/shared/logs-show.c does,
# minus the systemd-coredump user-id match (a host specific id) and minus glob patterns.
# Not modeled: absolute path arguments, --boot, --since, --grep, user units, other output.
# Set AWK to the name of an awk command (default awk).

nl='
'
expr=
die() {
  printf '%s\n' "$1" >&2
  exit 1
}
add() {
  expr=$expr$1$nl
}

level_number() {
  case $1 in
    emerg) echo 0 ;;
    alert) echo 1 ;;
    crit) echo 2 ;;
    err) echo 3 ;;
    warning) echo 4 ;;
    notice) echo 5 ;;
    info) echo 6 ;;
    debug) echo 7 ;;
    [0-7]) echo "$1" ;;
    *) return 1 ;;
  esac
}

unit_name() {
  # Simplified model of unit_name_mangle(): keep a known unit type suffix, else add ".service".
  case $1 in
    '') return 1 ;;
    *.service | *.socket | *.timer | *.slice | *.scope | *.mount | *.target | *.path | *.device | *.swap | *.automount) echo "$1" ;;
    *) echo "$1.service" ;;
  esac
}

units=
prio=
while [ "$#" -gt 0 ]; do
  case $1 in
    -u)
      [ "$#" -ge 2 ] || die 'option -u requires an argument'
      name=$(unit_name "$2") || die "Invalid unit name: $2"
      units=$units$name$nl
      shift 2
      ;;
    -p)
      [ "$#" -ge 2 ] || die 'option -p requires an argument'
      prio=$2
      shift 2
      ;;
    --)
      shift
      break
      ;;
    *) break ;;
  esac
done

if [ -n "$units" ]; then
  first=1
  while IFS= read -r u; do
    [ -n "$u" ] || continue
    [ "$first" = 1 ] || add +
    first=0
    add "_SYSTEMD_UNIT=$u"
    add +
    add '_SYSTEMD_CGROUP=/init.scope'
    add "UNIT=$u"
    add +
    add '_UID=0'
    add "OBJECT_SYSTEMD_UNIT=$u"
    add +
    add 'MESSAGE_ID=fc2e22bc6ee647b6b90729ab34a250b1'
    add '_UID=0'
    add "COREDUMP_UNIT=$u"
    case $u in
      *.slice)
        add +
        add "_SYSTEMD_SLICE=$u"
        ;;
      *) ;;
    esac
  done <<EOT
$units
EOT
  add '&&'
fi

if [ -n "$prio" ]; then
  case $prio in
    *..*)
      from=$(level_number "${prio%%..*}") || die "Failed to parse log level range $prio"
      to=$(level_number "${prio#*..}") || die "Failed to parse log level range $prio"
      ;;
    *)
      to=$(level_number "$prio") || die "Unknown log level $prio"
      from=0
      ;;
  esac
  if [ "$from" -gt "$to" ]; then
    swap=$from
    from=$to
    to=$swap
  fi
  i=$from
  while [ "$i" -le "$to" ]; do
    add "PRIORITY=$i"
    i=$((i + 1))
  done
  add '&&'
fi

have_term=0
for m in ${1+"$@"}; do
  if [ "$m" = + ]; then
    [ "$have_term" = 1 ] || die '"+" can only be used between terms.'
    add +
    have_term=0
  else
    case $m in
      *=*) ;;
      *) die "Failed to add match '$m': Invalid argument" ;;
    esac
    field=${m%%=*}
    case $field in
      '' | __* | *[!ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_]*)
        die "Failed to add match '$m': Invalid argument"
        ;;
      *) ;;
    esac
    add "$m"
    have_term=1
  fi
done
[ "$#" -eq 0 ] || [ "$have_term" = 1 ] || die '"+" can only be used between terms.'

# shellcheck disable=SC2016 # the awk program belongs to awk, not to the shell
JM_EXPR=$expr "${AWK:-awk}" '
function load(   n, lines, i, line, eq) {
  n = split(ENVIRON["JM_EXPR"], lines, "\n")
  g = 1; t = 1
  for (i = 1; i <= n; i++) {
    line = lines[i]
    if (line == "") continue
    if (line == "&&") { g++; t = 1; continue }
    if (line == "+") { t++; continue }
    eq = index(line, "=")
    np[g, t]++
    pf[g, t, np[g, t]] = substr(line, 1, eq - 1)
    pv[g, t, np[g, t]] = substr(line, eq + 1)
    if (t > nt[g]) nt[g] = t
    if (g > ng) ng = g
  }
}
function term_ok(gi, ti,   k, f) {
  split("", sat); split("", need)
  for (k = 1; k <= np[gi, ti]; k++) {
    f = pf[gi, ti, k]
    need[f] = 1
    if ((f SUBSEP pv[gi, ti, k]) in has) sat[f] = 1
  }
  for (f in need) if (!(f in sat)) return 0
  return 1
}
function group_ok(gi,   ti) {
  for (ti = 1; ti <= nt[gi]; ti++) if (np[gi, ti] > 0 && term_ok(gi, ti)) return 1
  return 0
}
function flush(   gi) {
  if (!seen) return
  for (gi = 1; gi <= ng; gi++) if (nt[gi] > 0 && !group_ok(gi)) { seen = 0; split("", has); msg = ""; return }
  print msg
  seen = 0; split("", has); msg = ""
}
BEGIN { load() }
$0 == "" { flush(); next }
{
  eq = index($0, "=")
  if (eq == 0) next
  key = substr($0, 1, eq - 1); val = substr($0, eq + 1)
  has[key SUBSEP val] = 1
  if (key == "MESSAGE") msg = val
  seen = 1
}
END { flush() }
'
