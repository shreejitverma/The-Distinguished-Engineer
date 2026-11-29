#!/bin/sh
# mkdata.sh - print N deterministic, valid event records: id TAB day TAB user TAB bytes.
# Every field is a pure function of the record number, so any awk prints the same bytes.
# Usage: mkdata.sh N [FIRST]    ids run from FIRST (default 1) to FIRST+N-1
awk -v n="$1" -v first="${2:-1}" 'BEGIN {
  for (i = first; i < first + n; i++) {
    printf "e%08d\t2026-11-%02d\tu%02d\t%d\n", i, (i * 7) % 5 + 1, (i * 13) % 37, (i * 2654435) % 99991 + 1
  }
}'
