#!/bin/sh
# shellcheck shell=sh
# sysctl_probe.sh - read-only probes of the kernel tunable interface and of the sysctl.d(5) text format.
# Part of 19-Shell-and-Unix-Engineering/12-Linux-System-Interfaces/sysctl-and-proc-sys
#
# Nothing here writes a kernel parameter: Linux modes only read /proc/sys, and macOS modes only read sysctl.
# Modes:
#   normalize KEY   map a dotted or slashed key to its path below /proc/sys (the sysctl.d(5) rule)
#   parse LINE      classify one sysctl.d line (a model of sysctl.d(5), not of one implementation)
#   value KEY       print one tunable (Linux: read /proc/sys directly; macOS: sysctl -n)
#   shape KEY       Linux: count lines and tab separators in a /proc/sys file
#   meta KEY        Linux: mode, st_size, streamed bytes and access(2) answers for a /proc/sys file
#   unknown KEY     macOS: exit status of sysctl on an unknown key, with and without -i
#   intarg VALUE    print ok or bad: VALUE is a strict decimal integer a script may hand to a sysctl write
#   checkkey KEY    print ok or bad: KEY has no empty or dot-only path component and no odd character

set -eu

PROC_SYS=/proc/sys

# normalize KEY: if the first separator is a dot, dots and slashes trade places; otherwise keep the key.
normalize() {
  key=$1
  before=${key%%[./]*}
  rest=${key#"$before"}
  case $rest in
    .*) printf '%s\n' "$key" | tr './' '/.' ;;
    *) printf '%s\n' "$key" ;;
  esac
}

# trim STRING: print STRING without leading and trailing whitespace.
trim() {
  lead=${1%%[![:space:]]*}
  out=${1#"$lead"}
  trail=${out##*[![:space:]]}
  printf '%s\n' "${out%"$trail"}"
}

# parse LINE: classify one configuration line the way sysctl.d(5) describes it.
parse() {
  line=$(trim "$1")
  case $line in
    '') printf 'kind=blank\n' ;;
    '#'* | ';'*) printf 'kind=comment\n' ;;
    *=*)
      key=${line%%=*}
      value=${line#*=}
      ignore=no
      case $key in
        -*)
          ignore=yes
          key=${key#-}
          ;;
        *) ;;
      esac
      key=$(trim "$key")
      value=$(trim "$value")
      printf 'kind=set ignore_failure=%s key=<%s> value=<%s>\n' "$ignore" "$key" "$value"
      ;;
    -*)
      key=$(trim "${line#-}")
      printf 'kind=exclude key=<%s>\n' "$key"
      ;;
    *) printf 'kind=invalid\n' ;;
  esac
}

# intarg VALUE: strict decimal only.
# The kernel also takes 0x hex and reads a leading 0 as octal, so a script that renders integers should emit neither.
# Accepts 0 or [1-9][0-9]* with an optional leading -, at most 20 characters (the longest token proc_get_long takes).
# It checks the shape, not the range of any one key.
intarg() {
  v=$1
  case $v in
    '' | *[!0-9-]*)
      printf 'bad\n'
      return 0
      ;;
    *) ;;
  esac
  n=${v#-}
  case $n in
    '' | -* | 0?*)
      printf 'bad\n'
      return 0
      ;;
    *) ;;
  esac
  if [ "${#v}" -gt 20 ]; then
    printf 'bad\n'
    return 0
  fi
  printf 'ok\n'
}

# checkkey KEY: after the sysctl.d(5) normalization, accept only characters that occur in real keys
# and refuse an empty or dot-only component, an absolute path, and a trailing slash.
# The character class is locale-dependent for non-ASCII letters, so a production check should run under LC_ALL=C.
checkkey() {
  p=$(normalize "$1")
  case $p in
    '' | /* | */ | *//* | . | .. | ./* | ../* | */. | */.. | */./* | */../*)
      printf 'bad\n'
      return 0
      ;;
    *[![:alnum:]_./-]*)
      printf 'bad\n'
      return 0
      ;;
    *) ;;
  esac
  printf 'ok\n'
}

# proc_path KEY: print the /proc/sys path for KEY, or fail when procfs has no such entry.
proc_path() {
  rel=$(normalize "$1")
  if [ ! -e "$PROC_SYS/$rel" ]; then
    printf 'error: unknown key %s\n' "$1" >&2
    return 1
  fi
  printf '%s/%s\n' "$PROC_SYS" "$rel"
}

action=${1:-help}
shift || true

case $action in
  normalize)
    normalize "$1"
    ;;
  parse)
    parse "$1"
    ;;
  value)
    case $(uname -s) in
      Linux)
        path=$(proc_path "$1") || exit 2
        cat "$path"
        ;;
      *)
        sysctl -n "$1"
        ;;
    esac
    ;;
  shape)
    path=$(proc_path "$1") || exit 2
    lines=$(wc -l <"$path" | tr -d ' ')
    content=$(cat "$path")
    tabs=$(printf '%s' "$content" | tr -cd '\t' | wc -c | tr -d ' ')
    printf 'lines=%s tabs=%s\n' "$lines" "$tabs"
    ;;
  meta)
    path=$(proc_path "$1") || exit 2
    listing=$(ls -ln "$path")
    read -r mode _ _ _ size _ <<EOT
$listing
EOT
    mode=$(printf '%.10s' "$mode")
    bytes=$(wc -c <"$path" | tr -d ' ')
    r=no
    w=no
    x=no
    [ -r "$path" ] && r=yes
    [ -w "$path" ] && w=yes
    [ -x "$path" ] && x=yes
    printf 'mode=%s size=%s bytes=%s r=%s w=%s x=%s\n' "$mode" "$size" "$bytes" "$r" "$w" "$x"
    ;;
  unknown)
    rc=0
    sysctl -n "$1" >/dev/null 2>&1 || rc=$?
    rc_i=0
    sysctl -in "$1" >/dev/null 2>&1 || rc_i=$?
    printf 'rc=%s rc_ignore=%s\n' "$rc" "$rc_i"
    ;;
  intarg)
    intarg "$1"
    ;;
  checkkey)
    checkkey "$1"
    ;;
  *)
    printf 'usage: %s {normalize|parse|value|shape|meta|unknown|intarg|checkkey} ARG\n' "$0" >&2
    exit 1
    ;;
esac
