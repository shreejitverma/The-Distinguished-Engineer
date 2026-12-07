#!/bin/sh
# pid-list.sh FILE: two readers hold FILE; show how this shell splits the pids lsof -t prints.
file=$1
gate=$file.gate
mkfifo "$gate" || exit 1
first=
second=
cleanup() {
  for job in "$first" "$second"; do
    [ -n "$job" ] || continue
    kill -KILL "$job" 2>/dev/null || :
    { wait "$job" || :; } 2>/dev/null
  done
  rm -f "$gate" "$file.pids"
}
trap cleanup EXIT
hold() {
  exec 3<"$file"
  read -r _ <"$gate"
}
hold &
first=$!
hold &
second=$!
# Query lsof until it reports both holders, then split that one listing two ways: a second
# lsof run on a loaded host can miss a holder, and the split is the subject here.
listing=$file.pids
tries=0
while [ "$tries" -lt 100 ]; do
  lsof -t -- "$file" >"$listing" 2>/dev/null || : >"$listing"
  n=$(awk 'END { print NR + 0 }' "$listing") || exit 1
  if [ "$n" = 2 ]; then
    break
  fi
  tries=$((tries + 1))
  /bin/sleep 0.1
done
echo "lsof-lines=$n"
pids=$(cat "$listing")
# shellcheck disable=SC2086,SC2248 # the point of this probe is the unquoted expansion
set -- $pids
echo "via-variable=$#"
# shellcheck disable=SC2046,SC2248,SC2312 # the point of this probe is the unquoted substitution
set -- $(cat "$listing")
echo "via-substitution=$#"
