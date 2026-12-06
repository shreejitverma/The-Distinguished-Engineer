#!/bin/sh
# cronmatch.sh - ask the cronspec.awk model what a five-field crontab time spec means.
#   cronmatch.sh expand SPEC                      print the value set of each field
#   cronmatch.sh match SPEC MIN HOUR DOM MON DOW  print match or nomatch for one minute
#   cronmatch.sh fires SPEC DOM MON DOW           print every HH:MM that day on which it fires
#   cronmatch.sh jump MINUTES                     classify a wakeup that is MINUTES late (cron.c)
# CRON_AWK picks the awk command (default awk); it may hold two words, such as "busybox awk".
# Exit status: 0 ok, 2 spec rejected, 64 usage.
set -u

here=${0%/*}
awkcmd=${CRON_AWK:-awk}
# CRON_AWK is a command plus arguments.
case ${ZSH_VERSION-} in
  '') ;;
  *) setopt SH_WORD_SPLIT ;;
esac
set -f

mode=${1-}
case $mode in
  expand)
    [ "$#" -eq 2 ] || exit 64
    # shellcheck disable=SC2086,SC2248 # CRON_AWK may be a two-word command
    exec $awkcmd -v mode=expand -v "spec=$2" -f "$here/cronspec.awk"
    ;;
  match)
    [ "$#" -eq 7 ] || exit 64
    # shellcheck disable=SC2086,SC2248 # CRON_AWK may be a two-word command
    exec $awkcmd -v mode=match -v "spec=$2" -v "min=$3" -v "hour=$4" -v "dom=$5" -v "mon=$6" -v "dow=$7" -f "$here/cronspec.awk"
    ;;
  fires)
    [ "$#" -eq 5 ] || exit 64
    # shellcheck disable=SC2086,SC2248 # CRON_AWK may be a two-word command
    exec $awkcmd -v mode=fires -v "spec=$2" -v "dom=$3" -v "mon=$4" -v "dow=$5" -f "$here/cronspec.awk"
    ;;
  jump)
    [ "$#" -eq 2 ] || exit 64
    # shellcheck disable=SC2086,SC2248 # CRON_AWK may be a two-word command
    exec $awkcmd -v mode=jump -v "diff=$2" -f "$here/cronspec.awk"
    ;;
  *)
    echo "usage: cronmatch.sh expand|match|fires|jump ARGS" >&2
    exit 64
    ;;
esac
