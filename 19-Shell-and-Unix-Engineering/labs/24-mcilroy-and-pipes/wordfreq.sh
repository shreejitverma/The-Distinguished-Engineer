#!/bin/sh
# wordfreq.sh K [FILE...]: the K most common words, McIlroy's six-stage pipeline
# from Bentley, "Programming Pearls: A Literate Program", CACM 29(6), June 1986.
# Stage 1 splits words onto lines, 2 folds case, 3 sorts, 4 counts runs,
# 5 orders by count, 6 keeps the first K lines.
# LC_ALL=C pins the collation so the output does not depend on the locale.
LC_ALL=C
export LC_ALL
k=$1
shift
# shellcheck disable=SC2312 # McIlroy's six-stage pipeline is the subject of the lab, and sed q closes early
cat -- "$@" \
  | tr -cs 'A-Za-z' '\n' \
  | tr '[:upper:]' '[:lower:]' \
  | sort \
  | uniq -c \
  | sort -rn \
  | sed "${k}q"
