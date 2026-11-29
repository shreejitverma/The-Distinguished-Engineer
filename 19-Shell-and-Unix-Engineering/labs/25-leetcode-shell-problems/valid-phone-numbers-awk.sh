#!/bin/sh
# LeetCode 193 in awk, with every digit spelled out instead of an interval expression {3}.
# The awk to run comes from $AWK so a test can try each installed implementation.
# usage: AWK=gawk valid-phone-numbers-awk.sh FILE
if [ "$#" -ne 1 ]; then
  echo "usage: valid-phone-numbers-awk.sh FILE" >&2
  exit 2
fi
# shellcheck disable=SC2016 # $0 belongs to awk, not to the shell
"${AWK:-awk}" '
BEGIN {
  d = "[0-9]"
  re = "^(" d d d "-|\\(" d d d "\\) )" d d d "-" d d d d "$"
}
$0 ~ re
' <"$1"
