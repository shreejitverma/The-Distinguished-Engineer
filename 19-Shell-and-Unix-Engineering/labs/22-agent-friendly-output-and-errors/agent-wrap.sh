#!/bin/sh
# agent-wrap: run a command and print a bounded summary of its output, keeping its exit status.
# Usage: agent-wrap.sh [-b BEGIN] [-e END] [-d DIR] -- COMMAND [ARG...]
# Merged stdout and stderr go to DIR/output.txt (DIR defaults to a fresh mktemp -d directory under
# ${TMPDIR:-/tmp}); stdin is /dev/null, so a command that prompts reads end-of-file instead of hanging.
# Output: a first line "exit: N", then the whole output when it has at most BEGIN+END lines,
# otherwise the first BEGIN lines, an omission marker naming the file, and the last END lines.
# Exit status: the command's own, so a harness that reads only the status still sees the truth.
set -u
prog=agent-wrap
begin=20
end=20
dir=

usage() {
  printf '%s: error: usage: %s [-b BEGIN] [-e END] [-d DIR] -- COMMAND [ARG...]\n' "$prog" "$prog" >&2
  exit 2
}

while getopts b:e:d: opt; do
  case $opt in
    b) begin=$OPTARG ;;
    e) end=$OPTARG ;;
    d) dir=$OPTARG ;;
    *) usage ;;
  esac
done
shift $((OPTIND - 1))
[ "$#" -gt 0 ] || usage
case $begin$end in
  '' | *[!0-9]*) usage ;;
  *) ;;
esac

if [ -z "$dir" ]; then
  dir=$(mktemp -d "${TMPDIR:-/tmp}/agent-wrap.XXXXXX") || {
    printf '%s: error: cannot create a scratch directory under %s\n' "$prog" "${TMPDIR:-/tmp}" >&2
    exit 1
  }
fi
if [ ! -d "$dir" ]; then
  printf '%s: error: %s is not a directory\n' "$prog" "$dir" >&2
  exit 1
fi
out=$dir/output.txt

"$@" >"$out" 2>&1 </dev/null
rc=$? # not "status": zsh makes status a read-only alias of ?

total=$(awk 'END { print NR }' "$out")
bytes=$(wc -c <"$out")
bytes=$((bytes + 0))
printf 'exit: %d\n' "$rc"
if [ "$total" -le $((begin + end)) ]; then
  cat "$out"
else
  head -n "$begin" "$out"
  printf '... %d lines omitted (%d bytes total); full output: %s\n' "$((total - begin - end))" "$bytes" "$out"
  tail -n "$end" "$out"
fi
exit "$rc"
