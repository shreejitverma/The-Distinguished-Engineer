#!/bin/sh
# Model of how journald treats a stdout stream when level prefixes are on (the default,
# SyslogLevelPrefix=yes): a line that starts with "<N>" (N in 0..7, optionally zero padded to
# two or three digits) takes priority N and loses the prefix; any other line keeps the stream's
# default priority; a line that is empty after the prefix is dropped.
# Mirrors syslog_parse_priority(.., with_facility=false) and stdout_stream_log() in systemd.
# usage: prefix_priority.sh [DEFAULT_PRIORITY]   stdin lines -> "PRIORITY<TAB>MESSAGE"
default=${1:-6}
case $default in
  [0-7]) ;;
  *)
    printf 'prefix_priority.sh: default priority must be 0..7: %s\n' "$default" >&2
    exit 2
    ;;
esac
while IFS= read -r line || [ -n "$line" ]; do
  prio=$default
  msg=$line
  case $line in
    "<"[0-7]">"*)
      prio=${line#"<"}
      prio=${prio%%">"*}
      msg=${line#*">"}
      ;;
    "<"0[0-7]">"*)
      prio=${line#"<0"}
      prio=${prio%%">"*}
      msg=${line#*">"}
      ;;
    "<"00[0-7]">"*)
      prio=${line#"<00"}
      prio=${prio%%">"*}
      msg=${line#*">"}
      ;;
    *) ;;
  esac
  if [ -z "$msg" ]; then
    continue
  fi
  printf '%s\t%s\n' "$prio" "$msg"
done
