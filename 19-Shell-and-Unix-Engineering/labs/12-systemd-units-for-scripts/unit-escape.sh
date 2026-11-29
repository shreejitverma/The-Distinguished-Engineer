#!/bin/sh
# unit-escape.sh: a model of systemd-escape(1) and of the unit-name escaping algorithm in
# systemd.unit(5) ("String Escaping for Inclusion in Unit Names").
#
# usage: unit-escape.sh [-u] [-p] [--suffix=SUFFIX] [--template=TEMPLATE] STRING...
#   default           escape each STRING
#   -u                unescape each STRING instead
#   -p                treat STRING as a file system path (simplify first; "/" is "-")
#   --suffix=SUFFIX   append ".SUFFIX" to each escaped string
#   --template=T      insert each escaped string into the unit name template T (foo@.service)
#
# Model limits: a path containing a ".." component is rejected, where systemd first drops
# leading ".." components of absolute paths. The result is checked against the examples in the
# systemd-escape(1) and systemd.unit(5) man pages, not against systemd's code.

LC_ALL=C
export LC_ALL

# emit_byte HEX: write the single byte whose value is HEX (two hex digits).
emit_byte() {
  oct=$(printf '%03o' "$((0x$1))")
  printf '%b' "\\0$oct"
}

# escape_bytes STRING: print the escaped form of STRING, without a newline.
# Every byte that is not an ASCII letter, digit, ":", "_" or "." becomes "\xNN"; "/" becomes "-";
# a "." is escaped when it is the first byte.
escape_bytes() {
  printf '%s' "$1" | od -An -v -tx1 | tr -s ' ' '\n' | {
    first=1
    while IFS= read -r h; do
      [ -n "$h" ] || continue
      case $h in
        2f) printf '%s' - ;;
        2e)
          if [ "$first" -eq 1 ]; then
            printf '\\x%s' "$h"
          else
            printf '%s' .
          fi
          ;;
        3[0-9] | 4[1-9a-f] | 5[0-9a] | 6[1-9a-f] | 7[0-9a] | 3a | 5f) emit_byte "$h" ;;
        *) printf '\\x%s' "$h" ;;
      esac
      first=0
    done
  }
}

# simplify_path PATH: print PATH without leading, trailing, duplicate or "." components.
# Exit status 1 when a ".." component is present.
simplify_path() {
  printf '%s\n' "$1" | tr -s '/' '\n' | {
    acc=
    while IFS= read -r c; do
      case $c in
        '' | .) continue ;;
        ..) exit 1 ;;
        *) ;;
      esac
      if [ -n "$acc" ]; then acc=$acc/$c; else acc=$c; fi
    done
    printf '%s' "$acc"
  }
}

# unescape_string ESCAPED PATHMODE: print the unescaped form, without a newline.
unescape_string() {
  s=$1
  if [ "$2" = path ]; then
    if [ "$s" = - ]; then
      printf '/'
      return 0
    fi
    printf '/'
  fi
  while [ -n "$s" ]; do
    case $s in
      '\x'[0-9a-f][0-9a-f]*)
        rest=${s#??}
        hex=${rest%"${rest#??}"}
        emit_byte "$hex"
        s=${rest#??}
        ;;
      -*)
        printf '/'
        s=${s#?}
        ;;
      \\*)
        printf 'unit-escape: bad escape sequence\n' >&2
        return 1
        ;;
      *)
        c=${s%"${s#?}"}
        printf '%s' "$c"
        s=${s#?}
        ;;
    esac
  done
}

unescape=0
pathmode=
suffix=
template=
while [ "$#" -gt 0 ]; do
  case $1 in
    -u) unescape=1 ;;
    -p) pathmode=path ;;
    --suffix=*) suffix=${1#--suffix=} ;;
    --template=*) template=${1#--template=} ;;
    --)
      shift
      break
      ;;
    *) break ;;
  esac
  shift
done

sep=
for arg in "$@"; do
  printf '%s' "$sep"
  sep=' '
  if [ "$unescape" -eq 1 ]; then
    unescape_string "$arg" "$pathmode" || exit 1
    continue
  fi
  if [ -n "$pathmode" ]; then
    arg=$(simplify_path "$arg") || {
      printf 'unit-escape: path contains ".."\n' >&2
      exit 1
    }
    if [ -z "$arg" ]; then
      esc=-
    else
      esc=$(escape_bytes "$arg")
    fi
  else
    esc=$(escape_bytes "$arg")
  fi
  if [ -n "$template" ]; then
    printf '%s@%s.%s' "${template%%@*}" "$esc" "${template#*@.}"
  else
    printf '%s' "$esc"
  fi
  if [ -n "$suffix" ]; then printf '.%s' "$suffix"; fi
done
printf '\n'
