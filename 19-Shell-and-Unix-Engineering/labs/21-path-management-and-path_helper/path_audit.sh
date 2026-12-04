#!/bin/sh
# path_audit.sh [PATH_VALUE]: report the hazards in a PATH value (default: the current PATH), one per line:
#   KIND INDEX ENTRY
# KIND is empty, relative, tilde, duplicate, missing, or writable (a directory anyone can write to
# that is not sticky). INDEX is 1-based. The last line is "findings N". Exit status: 0 when clean, 1 otherwise.
# The audit runs find through the standard utility path so a hostile PATH cannot redirect it.
case $0 in
  */*) here=${0%/*} ;;
  *) here=. ;;
esac
# shellcheck source=SCRIPTDIR/pathlib.sh
. "$here/pathlib.sh"

audit_seen=:
audit_count=0

audit_report() {
  printf '%s %s %s\n' "$1" "$2" "$3"
  audit_count=$((audit_count + 1))
}

audit_entry() {
  audit_index=$1
  audit_dir=$2
  # shellcheck disable=SC2088 # the quoted tilde is the literal character a PATH entry may start with
  case $audit_dir in
    "")
      audit_report empty "$audit_index" '(empty)'
      return 0
      ;;
    "~" | "~/"*)
      audit_report tilde "$audit_index" "$audit_dir"
      return 0
      ;;
    /*) ;;
    *)
      audit_report relative "$audit_index" "$audit_dir"
      return 0
      ;;
  esac
  case $audit_seen in
    *":$audit_dir:"*) audit_report duplicate "$audit_index" "$audit_dir" ;;
    *) ;;
  esac
  audit_seen=$audit_seen$audit_dir:
  if [ ! -d "$audit_dir" ]; then
    audit_report missing "$audit_index" "$audit_dir"
    return 0
  fi
  audit_w=$(find "$audit_dir/." -prune -type d -perm -0002 ! -perm -1000 -print 2>/dev/null) || audit_w=
  if [ -n "$audit_w" ]; then
    audit_report writable "$audit_index" "$audit_dir"
  fi
}

audit_target=${1-$PATH}
audit_std=$(command -p getconf PATH) || audit_std=/usr/bin:/bin
PATH=$audit_std
path_foreach audit_entry "$audit_target"
printf 'findings %s\n' "$audit_count"
[ "$audit_count" -eq 0 ]
