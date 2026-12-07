#!/bin/sh
# tsfields.sh FILE DISPLAY_FILTER FIELD...
# Print the named tshark fields, tab separated, for every packet of FILE that DISPLAY_FILTER
# selects. Name resolution is off (-n) so the output does not depend on DNS or /etc/services, and
# --log-level warning suppresses informational startup messages (such as TShark 5.0's missing JSON
# dictionary notice) while keeping filter and file errors on stderr.
set -eu

file=${1:?usage: tsfields.sh FILE DISPLAY_FILTER FIELD...}
filter=${2:?usage: tsfields.sh FILE DISPLAY_FILTER FIELD...}
shift 2
[ "$#" -gt 0 ] || {
  echo "tsfields: give at least one field" >&2
  exit 1
}

# turn "f1 f2" into "-e f1 -e f2": each pass drops the oldest word and appends its -e form
for field in "$@"; do
  set -- "$@" -e "$field"
  shift
done
exec tshark --log-level warning -n -r "$file" -Y "$filter" -T fields "$@"
