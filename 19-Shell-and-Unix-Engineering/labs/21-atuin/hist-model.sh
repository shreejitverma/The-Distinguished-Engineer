#!/bin/sh
# hist-model.sh - a small model of the history capture protocol Atuin uses.
#
# This is a MODEL, not Atuin: a tab-separated file stands in for history.db, and
# only the rules the note explains are modelled (the hook protocol, the save
# filters, the filter modes, dedup after filtering).
#
# usage:
#   hist-model.sh start STORE COMMAND                  print an id, or nothing when the command is filtered
#   hist-model.sh end STORE ID EXIT [DURATION_NS]      finish the row that `start` created
#   hist-model.sh search STORE MODE FILTER QUERY       MODE: prefix|fulltext|fuzzy  FILTER: global|host|session|directory
#   hist-model.sh list STORE                           print "exit<TAB>duration<TAB>command" for every live row
#
# environment (all optional):
#   LAB_NOW        timestamp in nanoseconds standing in for "now" (default 1000000000)
#   LAB_SESSION, LAB_HOST, LAB_CWD   the context stamped on a new row and used by search filters
#   HIST_FILTER, CWD_FILTER          extended regular expressions, unanchored, like history_filter and cwd_filter
#   SECRETS_FILTER                   1 (default) drops commands that contain an AWS access key id
#   STORE_FAILED                     1 (default) keeps failed commands; 0 deletes them in `end`
#
# Row layout: id, timestamp, duration, exit, session, host, cwd, command, deleted.
# Model restriction: a command may not contain a tab or a newline.

TAB=$(printf '\t')
NL='
'

fail() {
  printf 'hist-model: %s\n' "$*" >&2
  exit 2
}

# should_save CMD CWD: the model of History::should_save (leading space, empty, history_filter,
# cwd_filter, secrets_filter).
should_save() {
  case $1 in
    '' | ' '*) return 1 ;;
    *"$TAB"* | *"$NL"*) fail 'a command may not contain a tab or newline' ;;
    *) ;;
  esac
  if [ -n "${HIST_FILTER-}" ] && printf '%s\n' "$1" | grep -Eq -e "${HIST_FILTER}"; then
    return 1
  fi
  if [ -n "${CWD_FILTER-}" ] && printf '%s\n' "$2" | grep -Eq -e "${CWD_FILTER}"; then
    return 1
  fi
  if [ "${SECRETS_FILTER-1}" = 1 ] && printf '%s\n' "$1" | grep -Eq 'A[KS]IA[0-9A-Z]{16}'; then
    return 1
  fi
  return 0
}

cmd_start() {
  store=$1
  command_line=$2
  cwd=${LAB_CWD-/work}
  if ! should_save "$command_line" "$cwd"; then
    return 0
  fi
  [ -e "$store" ] || : >"$store"
  rows=$(awk 'END { print NR }' "$store")
  id=$(printf 'h%04d' $((rows + 1)))
  # A started row is half complete: exit and duration are both -1 until `end` runs.
  printf '%s\t%s\t-1\t-1\t%s\t%s\t%s\t%s\t0\n' \
    "$id" "${LAB_NOW-1000000000}" "${LAB_SESSION-s1}" "${LAB_HOST-host1}" "$cwd" "$command_line" >>"$store"
  printf '%s\n' "$id"
}

cmd_end() {
  store=$1
  id=$2
  exit_code=$3
  given=${4-}
  [ -e "$store" ] || : >"$store"
  row=$(ID=$id awk -F '\t' '$1 == ENVIRON["ID"] { print $2 "\t" $3; exit }' "$store")
  # An unknown id is not an error: the hook runs in the background and must stay quiet.
  [ -n "$row" ] || return 0
  started=${row%%"$TAB"*}
  old_duration=${row#*"$TAB"}
  # A row that already has a duration was finished once; a second end must not change it.
  if [ "$old_duration" -gt 0 ]; then
    return 0
  fi
  if [ "${STORE_FAILED-1}" = 0 ] && [ "$exit_code" -gt 0 ]; then
    ID=$id awk -F '\t' '$1 != ENVIRON["ID"] { print }' "$store" >"$store.tmp"
    mv "$store.tmp" "$store"
    return 0
  fi
  if [ -n "$given" ]; then
    duration=$given
  else
    duration=$((${LAB_NOW-1000000000} - started))
  fi
  ID=$id EXIT=$exit_code DURATION=$duration awk -F '\t' -v OFS='\t' '
    $1 == ENVIRON["ID"] { $3 = ENVIRON["DURATION"]; $4 = ENVIRON["EXIT"] }
    { print }' "$store" >"$store.tmp"
  mv "$store.tmp" "$store"
}

cmd_search() {
  store=$1
  mode=$2
  filter=$3
  query=$4
  case $mode in
    prefix | fulltext | fuzzy) ;;
    *) fail "unknown mode: $mode" ;;
  esac
  case $filter in
    global | host | session | directory) ;;
    *) fail "unknown filter mode: $filter" ;;
  esac
  [ -e "$store" ] || : >"$store"
  # The filter runs first, then the newest row of each command wins (dedup), then order is newest first.
  MODE=$mode FILTER=$filter QUERY=$query SESSION=${LAB_SESSION-s1} HOST=${LAB_HOST-host1} CWD=${LAB_CWD-/work} \
    awk -F '\t' '
    BEGIN {
      q = ENVIRON["QUERY"]
      smart = (q != tolower(q))
      if (!smart) { q = tolower(q) }
    }
    $9 == 1 { next }
    ENVIRON["FILTER"] == "session" && $5 != ENVIRON["SESSION"] { next }
    ENVIRON["FILTER"] == "host" && $6 != ENVIRON["HOST"] { next }
    ENVIRON["FILTER"] == "directory" && $7 != ENVIRON["CWD"] { next }
    {
      c = $8
      if (!smart) { c = tolower(c) }
      ok = 1
      if (q != "") {
        if (ENVIRON["MODE"] == "prefix") {
          ok = (index(c, q) == 1)
        } else if (ENVIRON["MODE"] == "fulltext") {
          ok = (index(c, q) > 0)
        } else {
          pos = 1
          for (i = 1; i <= length(q); i++) {
            p = index(substr(c, pos), substr(q, i, 1))
            if (p == 0) { ok = 0; break }
            pos += p
          }
        }
      }
      if (ok) { n++; cmds[n] = $8 }
    }
    END {
      for (i = n; i >= 1; i--) {
        if (!(cmds[i] in seen)) { seen[cmds[i]] = 1; print cmds[i] }
      }
    }' "$store"
}

cmd_list() {
  [ -e "$1" ] || : >"$1"
  awk -F '\t' '$9 != 1 { print $4 "\t" $3 "\t" $8 }' "$1"
}

case ${1-} in
  start)
    [ "$#" -eq 3 ] || fail 'usage: start STORE COMMAND'
    cmd_start "$2" "$3"
    ;;
  end)
    [ "$#" -ge 4 ] && [ "$#" -le 5 ] || fail 'usage: end STORE ID EXIT [DURATION]'
    cmd_end "$2" "$3" "$4" "${5-}"
    ;;
  search)
    [ "$#" -eq 5 ] || fail 'usage: search STORE MODE FILTER QUERY'
    cmd_search "$2" "$3" "$4" "$5"
    ;;
  list)
    [ "$#" -eq 2 ] || fail 'usage: list STORE'
    cmd_list "$2"
    ;;
  *) fail 'usage: hist-model.sh start|end|search|list ...' ;;
esac
