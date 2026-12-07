#!/bin/sh
# kmsg-decode: decode records in the /dev/kmsg format into "FACILITY.LEVEL [sec.usec] text".
# Format: "pri,seq,usec,flags[,...];text"; a line starting with a space continues the record.
# Escapes such as \x1b in the text are left as written, never expanded (a log line is untrusted).
# shellcheck disable=SC2312 # the helpers only print a name; a failed helper shows up as an empty field the tests compare
# Usage: kmsg-decode.sh [-l MAXLEVEL] [FILE]    (default input: standard input)
maxlevel=7
if [ "${1-}" = -l ]; then
  maxlevel=$2
  shift 2
fi
[ "$#" -le 1 ] || exit 2
if [ "$#" -eq 1 ]; then
  exec <"$1" || exit 1
fi

facility_name() {
  case $1 in
    0) echo kern ;; 1) echo user ;; 2) echo mail ;; 3) echo daemon ;;
    4) echo auth ;; 5) echo syslog ;; 6) echo lpr ;; 7) echo news ;;
    8) echo uucp ;; 9) echo cron ;; 10) echo authpriv ;; 11) echo ftp ;;
    16 | 17 | 18 | 19 | 20 | 21 | 22 | 23) echo "local$(($1 - 16))" ;;
    *) echo "fac$1" ;;
  esac
}

level_name() {
  case $1 in
    0) echo emerg ;; 1) echo alert ;; 2) echo crit ;; 3) echo err ;;
    4) echo warn ;; 5) echo notice ;; 6) echo info ;; 7) echo debug ;;
    *) echo "lvl$1" ;;
  esac
}

prev=
show=0
while IFS= read -r line; do
  case $line in
    ' '*)
      [ "$show" -eq 1 ] && printf '    %s\n' "${line# }"
      continue
      ;;
    *) ;;
  esac
  head=${line%%\;*}
  text=${line#*\;}
  pri=${head%%,*}
  rest=${head#*,}
  seq=${rest%%,*}
  rest=${rest#*,}
  usec=${rest%%,*}
  rest=${rest#*,}
  flags=${rest%%,*}
  level=$((pri & 7))
  facility=$((pri >> 3))
  if [ -n "$prev" ] && [ "$seq" -gt "$((prev + 1))" ]; then
    printf -- '-- lost %d records --\n' "$((seq - prev - 1))"
  fi
  prev=$seq
  if [ "$level" -gt "$maxlevel" ]; then
    show=0
    continue
  fi
  show=1
  mark=
  [ "$flags" = c ] && mark=' (fragment)'
  # Split usec into seconds and microseconds as a string: mksh arithmetic is 32-bit, so
  # $((usec / 1000000)) wraps once a machine has been up for about 36 minutes.
  while [ "${#usec}" -lt 7 ]; do usec=0$usec; done
  sec=${usec%??????}
  frac=${usec#"$sec"}
  sec=${sec#"${sec%%[!0]*}"}
  printf '%s.%s [%5s.%s] %s%s\n' "$(facility_name "$facility")" "$(level_name "$level")" \
    "${sec:-0}" "$frac" "$text" "$mark"
done
