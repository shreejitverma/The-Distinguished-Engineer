#!/bin/sh
# gen-makefile.sh: write a large generated makefile for the size tests.
# Usage: gen-makefile.sh lines N [one] FILE    N recipe lines of "@:" under the default SHELL, with .ONESHELL if "one" is given
#        gen-makefile.sh bytes N FILE          a .ONESHELL recipe of about N bytes in 100-byte lines, run by bin/sh
# The text is built with awk only, so the shell under test is the only interpreter involved.
# Example: gen-makefile.sh lines 3 out.mk  ->  out.mk holds "all:" and three "@:" recipe lines
set -eu
case $0 in
  */*) dir=${0%/*} ;;
  *) dir=. ;;
esac
here=$(cd "$dir" && pwd)
case ${1-} in
  lines)
    n=$2
    if [ "$#" -eq 4 ]; then
      one=$3
      file=$4
    else
      one=
      file=$3
    fi
    awk -v n="$n" -v one="$one" 'BEGIN {
      if (one == "one") print ".ONESHELL:"
      print "all:"
      for (i = 0; i < n; i++) print "\t@:"
    }' >"$file"
    ;;
  bytes)
    n=$2
    file=$3
    awk -v n="$((n / 100))" -v here="$here" 'BEGIN {
      print "SHELL = " here "/bin/sh"
      print ".ONESHELL:"
      print "all:"
      for (i = 0; i < n; i++) printf "\t:%98d\n", i
    }' >"$file"
    ;;
  *)
    echo "gen-makefile.sh: unknown mode ${1-}" >&2
    exit 2
    ;;
esac
