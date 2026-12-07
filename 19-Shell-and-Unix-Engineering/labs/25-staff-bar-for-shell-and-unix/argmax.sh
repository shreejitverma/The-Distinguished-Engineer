#!/bin/sh
# argmax.sh MODE: the exec-time argument limit, and the tool that works within it.
#   e2big   one 4 MiB argument fails to exec an external command but passes through a builtin.
#   xargs   200000 arguments reach an external command intact, in more than one invocation.
# Usage: argmax.sh e2big|xargs
case ${1-} in
  e2big)
    # shellcheck disable=SC2312 # NUL bytes from /dev/zero must stream directly into tr
    big=$(head -c 4194304 /dev/zero | tr '\0' a)
    env true small
    small=$?
    env true "$big" 2>/dev/null
    large=$?
    # echo is a builtin in every matrix shell, whereas printf is external in mksh and posh.
    # shellcheck disable=SC2000 # passing $big as a builtin command argument is the point of the probe
    bytes=$(echo "$big" | wc -c)
    bytes=$((bytes - 1))
    if [ "$large" -ne 0 ]; then failed=yes; else failed=no; fi
    printf 'small=%s large-failed=%s builtin-bytes=%s\n' "$small" "$failed" "$bytes"
    ;;
  xargs)
    # shellcheck disable=SC2312 # streaming pipeline tests xargs batching directly
    awk 'BEGIN { for (i = 1; i <= 200000; i++) print "arg" i }' \
      | xargs /bin/echo \
      | awk '{ n += NF; lines++ } END { printf "args=%d batched=%s\n", n, (lines > 1 ? "yes" : "no") }'
    ;;
  *)
    echo "usage: argmax.sh e2big|xargs" >&2
    exit 2
    ;;
esac
