#!/bin/sh
# pid-list.sh FILE: two readers hold FILE; show how this shell splits the pids lsof -t prints.
file=$1
# shellcheck disable=SC2217 # sleep never reads stdin; the redirection only makes it hold the file
/bin/sleep 5 <"$file" &
# shellcheck disable=SC2217 # sleep never reads stdin; the redirection only makes it hold the file
/bin/sleep 5 <"$file" &
tries=0
while [ "$tries" -lt 100 ]; do
  n=$(lsof -t -- "$file" 2>/dev/null | awk 'END { print NR }')
  if [ "$n" = 2 ]; then
    break
  fi
  tries=$((tries + 1))
  /bin/sleep 0.1
done
echo "lsof-lines=$n"
pids=$(lsof -t -- "$file")
# shellcheck disable=SC2086,SC2248 # the point of this probe is the unquoted expansion
set -- $pids
echo "via-variable=$#"
# shellcheck disable=SC2046,SC2248,SC2312 # the point of this probe is the unquoted substitution
set -- $(lsof -t -- "$file")
echo "via-substitution=$#"
wait
