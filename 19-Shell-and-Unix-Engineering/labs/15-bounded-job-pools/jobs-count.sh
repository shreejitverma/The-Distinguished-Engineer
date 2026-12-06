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
while kill -0 "$second" 2>/dev/null; do :; done
rp2=$(count jobs -rp)
p2=$(count jobs -p)
printf '%s\n' 'done' >"$dir/first"
echo "before rp=$rp1 p=$p1 after rp=$rp2 p=$p2"
wait "$first"
