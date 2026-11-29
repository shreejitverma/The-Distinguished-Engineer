#!/bin/sh
# Measure what a carriage return does to shell data, using files this script writes itself.
#
#   crlf_probe.sh read DIR     length of a line read with `read -r` from an LF file and a CRLF file
#   crlf_probe.sh subst DIR    length of the same files through $(cat FILE), raw and after `tr -d`
#   crlf_probe.sh compare      a value that ends in CR against the same value without it
#
# DIR must already exist; the script writes lf.txt and crlf.txt in it and nothing else.

mode=${1:-}
cr=$(printf '\r')

write_files() {
  printf 'abc\n' >"$1/lf.txt"
  printf 'abc\r\n' >"$1/crlf.txt"
}

case $mode in
  read)
    write_files "${2:?directory}"
    read -r lf_line <"$2/lf.txt"
    read -r crlf_line <"$2/crlf.txt"
    stripped=${crlf_line%"$cr"}
    echo "lf=${#lf_line} crlf=${#crlf_line} stripped=${#stripped}"
    ;;
  subst)
    write_files "${2:?directory}"
    lf_value=$(/bin/cat "$2/lf.txt")
    crlf_value=$(/bin/cat "$2/crlf.txt")
    fixed_value=$(/bin/cat "$2/crlf.txt" | tr -d '\r')
    echo "lf=${#lf_value} crlf=${#crlf_value} fixed=${#fixed_value}"
    ;;
  compare)
    dirty=$(printf 'a\r')
    clean=${dirty%"$cr"}
    case $dirty in
      a) dirty_match=yes ;;
      *) dirty_match=no ;;
    esac
    case $clean in
      a) clean_match=yes ;;
      *) clean_match=no ;;
    esac
    if [ "$dirty" = a ]; then
      dirty_test=yes
    else
      dirty_test=no
    fi
    echo "case=$dirty_match test=$dirty_test after-strip=$clean_match"
    ;;
  *)
    echo "usage: crlf_probe.sh read DIR | subst DIR | compare" >&2
    exit 2
    ;;
esac
