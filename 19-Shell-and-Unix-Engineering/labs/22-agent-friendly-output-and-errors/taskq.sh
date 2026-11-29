#!/bin/sh
# taskq: a small task query CLI that follows the agent-friendly output and error rules.
# Data: the tab-separated file named by TASKQ_FILE, one task per line: id, state, title.
# Usage: taskq.sh                              summary of the task file (content first)
#        taskq.sh list [--state open|closed] [--json]
#        taskq.sh close ID                     idempotent: closing a closed task is a no-op
# Exit status: 0 success (an empty result and a no-op are success), 1 runtime failure, 2 usage error.
# Channels: data on stdout; "error:" and "help:" lines on stderr; it never prompts and never reads stdin.
# Color: only when stdout is a terminal, NO_COLOR is unset or empty, and TERM is not dumb.
prog=taskq

# clean TEXT: set `cleaned` to TEXT without control characters, cut to 200 bytes, safe to echo in a message.
clean() {
  cleaned=$(printf '%s' "$1" | tr -d '\000-\037\177' | cut -c 1-200)
}

# fail STATUS MESSAGE [HELP...]: print one error line and any help lines on stderr, then exit STATUS.
fail() {
  fail_status=$1
  shift
  printf '%s: error: %s\n' "$prog" "$1" >&2
  shift
  for fail_line in "$@"; do
    printf '%s: help: %s\n' "$prog" "$fail_line" >&2
  done
  exit "$fail_status"
}

# rows: the data file with control characters removed, so task text cannot smuggle terminal escapes.
rows() {
  tr -d '\000-\010\013-\037\177' <"$file"
}

# count_state STATE: number of tasks in STATE; an empty STATE counts every task.
count_state() {
  rows | awk -F '\t' -v s="$1" 's == "" || $2 == s { n++ } END { print n + 0 }'
}

use_color() {
  [ -t 1 ] && [ -z "${NO_COLOR-}" ] && [ "${TERM-dumb}" != dumb ]
}

home() {
  total=$(count_state '')
  n_open=$(count_state open)
  n_closed=$(count_state closed)
  printf 'tasks: %s total (open %s, closed %s)\n' "$total" "$n_open" "$n_closed"
  printf '%s\n' "help: run \`taskq list --state open\` to list open tasks"
}

list() {
  state=
  json=0
  while [ "$#" -gt 0 ]; do
    case $1 in
      --state)
        [ "$#" -ge 2 ] || fail 2 '--state needs a value' 'valid states: open, closed'
        state=$2
        shift 2
        ;;
      --json)
        json=1
        shift
        ;;
      *)
        clean "$1"
        fail 2 "unknown flag $cleaned for list" 'valid flags: --state open|closed, --json'
        ;;
    esac
  done
  case $state in
    '' | open | closed) ;;
    *)
      clean "$state"
      fail 2 "invalid state \"$cleaned\"" 'valid states: open, closed'
      ;;
  esac
  total=$(count_state '')
  count=$(count_state "$state")
  body=$(rows | awk -F '\t' -v s="$state" 's == "" || $2 == s')
  if [ "$json" -eq 1 ]; then
    escaped=$(printf '%s\n' "$body" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')
    printf '%s\n' "$escaped" | awk -F '\t' -v count="$count" -v total="$total" '
      BEGIN { printf "{\"count\":%d,\"total\":%d,\"tasks\":[", count, total }
      NF { printf "%s{\"id\":\"%s\",\"state\":\"%s\",\"title\":\"%s\"}", (n++ ? "," : ""), $1, $2, $3 }
      END { print "]}" }'
    return 0
  fi
  printf 'count: %s of %s total\n' "$count" "$total"
  if [ "$count" -eq 0 ]; then
    if [ -n "$state" ]; then
      printf 'no tasks match state=%s\n' "$state"
    else
      printf 'no tasks\n'
    fi
    return 0
  fi
  printf 'id\tstate\ttitle\n'
  if use_color; then
    on=$(printf '\033[1m')
    off=$(printf '\033[0m')
    printf '%s\n' "$body" | awk -F '\t' -v OFS='\t' -v on="$on" -v off="$off" '{ $2 = on $2 off; print }'
  else
    printf '%s\n' "$body"
  fi
}

close_task() {
  [ "$#" -eq 1 ] || fail 2 'close takes exactly one ID' 'usage: taskq close ID'
  id=$1
  case $id in
    '' | *[!0-9]*)
      clean "$id"
      fail 2 "invalid id \"$cleaned\"" 'ids are positive integers'
      ;;
    *) ;;
  esac
  current=$(rows | awk -F '\t' -v id="$id" '$1 == id { print $2 }')
  [ -n "$current" ] || fail 1 "no task with id $id" "run \`taskq list\` to see the ids"
  if [ "$current" = closed ]; then
    printf 'task %s: already closed (no-op)\n' "$id"
    return 0
  fi
  tmp=$file.tmp.$$
  if awk -F '\t' -v OFS='\t' -v id="$id" '$1 == id { $2 = "closed" } { print }' "$file" >"$tmp" && mv "$tmp" "$file"; then
    printf 'task %s: closed\n' "$id"
  else
    rm -f "$tmp"
    fail 1 "cannot update $file" 'check that the directory is writable'
  fi
}

cmd=${1-}
case $cmd in
  '' | list | close) ;;
  *)
    clean "$cmd"
    fail 2 "unknown command $cleaned" 'valid commands: list, close (no command shows a summary)'
    ;;
esac
file=${TASKQ_FILE-}
[ -n "$file" ] || fail 2 'TASKQ_FILE is not set' 'export TASKQ_FILE=/path/to/tasks.tsv (tab-separated: id, state, title)'
if [ ! -r "$file" ]; then
  clean "$file"
  fail 1 "cannot read the task file $cleaned" 'check that the path exists and is readable'
fi
case $cmd in
  '') home ;;
  list)
    shift
    list "$@"
    ;;
  close)
    shift
    close_task "$@"
    ;;
  *) fail 1 'internal error: unreachable command' ;;
esac
