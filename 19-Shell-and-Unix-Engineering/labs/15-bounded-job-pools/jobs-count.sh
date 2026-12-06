#!/bin/sh
# jobs-count.sh DIR: start two background jobs in DIR and count them with the usual jobs idioms
# before and after one job has exited (the true running count is 2, then 1).
# Prints "before rp=A p=B after rp=C p=D"; each is the line count of "jobs -rp" or "jobs -p" run in a
# command substitution, with stderr merged so an unsupported option counts as a line.
dir=${1:?jobs-count.sh requires a scratch directory}
mkfifo "$dir/first" "$dir/second" || exit 2
(IFS= read -r release <"$dir/first" && [ "$release" = 'done' ]) &
first=$!
(IFS= read -r release <"$dir/second" && [ "$release" = 'done' ]) &
second=$!
count() {
  # $(...) runs in a subshell in every shell, which is the point: some give it the job table.
  # shellcheck disable=SC2312 # the job diagnostic counts as a line even when jobs exits nonzero
  "$@" 2>&1 | awk 'END { print NR + 0 }'
}
rp1=$(count jobs -rp)
p1=$(count jobs -p)
printf '%s\n' 'done' >"$dir/second"
# Give the shell a chance to collect the child without consuming its status with wait.
tries=0
zombies=0
while kill -0 "$second" 2>/dev/null; do
  if [ -r "/proc/$second/status" ]; then
    state=$(awk '$1 == "State:" { print $2; exit }' "/proc/$second/status" 2>/dev/null)
  else
    state=$(ps -o stat= -p "$second" 2>/dev/null)
  fi
  case $state in
    "") break ;;
    Z*)
      zombies=$((zombies + 1))
      [ "$zombies" -lt 2 ] || break
      ;;
    *) ;;
  esac
  tries=$((tries + 1))
  [ "$tries" -lt 100 ] || break
  sleep 0.1
done
rp2=$(count jobs -rp)
p2=$(count jobs -p)
printf '%s\n' 'done' >"$dir/first"
echo "before rp=$rp1 p=$p1 after rp=$rp2 p=$p2"
wait "$first"
