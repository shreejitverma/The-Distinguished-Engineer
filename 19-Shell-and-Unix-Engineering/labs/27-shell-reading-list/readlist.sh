#!/bin/sh
# readlist.sh: validate and query a reading list kept as a tab-separated file.
# Columns: stage (one digit), minutes, kind, stem, source; no empty field, one row per source.
# Usage:
#   readlist.sh lint FILE         report every bad row; exit 1 if any
#   readlist.sh order FILE        print "stage<TAB>stem" in reading order (stage, then file order)
#   readlist.sh hours FILE        print minutes per stage and the total
#   readlist.sh stems FILE ROOT   check that every stem names exactly one ROOT/**/STEM.md
# Set READLIST_AWK to the path of another awk (a single word) to run the awk steps under it.
set -u

tab=$(printf '\t') || exit 1

usage() {
  printf 'usage: readlist.sh lint FILE | order FILE | hours FILE | stems FILE ROOT\n' >&2
  exit 2
}

# run_awk ARG...: awk in the C locale, so byte-oriented behavior does not depend on the caller.
run_awk() {
  LC_ALL=C "${READLIST_AWK:-awk}" "$@"
}

# lint FILE: print every problem, then "ok: N rows" when there is none; status 1 on any problem.
lint() {
  file=$1
  lint_status=0
  bytes=$(run_awk '/[^[:print:]\t]/ { printf "line %d: non-printable or non-ASCII byte\n", NR }' "$file") || return 1
  report=$(
    run_awk -F '\t' '
      NF != 5 {
        printf "line %d: expected 5 fields, got %d\n", NR, NF
        bad = 1
        next
      }
      {
        empty = 0
        for (i = 1; i <= 5; i++) {
          if ($i == "") {
            printf "line %d: field %d is empty\n", NR, i
            empty = 1
          }
        }
        if (empty) {
          bad = 1
          next
        }
        if ($1 !~ /^[0-9]$/) {
          printf "line %d: stage must be one digit, got %s\n", NR, $1
          bad = 1
        }
        if ($2 !~ /^[1-9][0-9]*$/) {
          printf "line %d: minutes must be a positive integer, got %s\n", NR, $2
          bad = 1
        }
        if ($3 !~ /^(standard|paper|manual|source|manpage|wiki|book|cve)$/) {
          printf "line %d: unknown kind %s\n", NR, $3
          bad = 1
        }
        if ($5 in seen) {
          printf "line %d: duplicate source %s (first on line %d)\n", NR, $5, seen[$5]
          bad = 1
        } else {
          seen[$5] = NR
        }
      }
      END {
        if (NR == 0) {
          print "no rows"
          bad = 1
        }
        exit bad
      }' "$file"
  ) || lint_status=1
  if [ -n "$bytes" ]; then
    lint_status=1
    printf '%s\n' "$bytes"
  fi
  if [ -n "$report" ]; then
    printf '%s\n' "$report"
  fi
  if [ "$lint_status" -eq 0 ]; then
    rows=$(run_awk 'END { print NR }' "$file") || return 1
    printf 'ok: %s rows\n' "$rows"
  fi
  return "$lint_status"
}

# check FILE: stay silent on a valid list; otherwise show lint's report on stderr and exit 1.
check() {
  if ! out=$(lint "$1"); then
    printf '%s\n' "$out" >&2
    exit 1
  fi
}

order() {
  run_awk -F '\t' '{ printf "%s\t%d\t%s\n", $1, NR, $4 }' "$1" | sort -t "$tab" -k1,1n -k2,2n | cut -f1,3
}

hours() {
  run_awk -F '\t' '
    { m[$1] += $2; total += $2 }
    END {
      for (s = 0; s <= 9; s++) {
        if (s in m) {
          printf "stage %d: %d min\n", s, m[s]
        }
      }
      printf "total: %d min (%d h %d min)\n", total, int(total / 60), total % 60
    }' "$1"
}

# stems FILE ROOT: every stem in column 4 must match exactly one STEM.md under ROOT.
stems() {
  file=$1
  root=$2
  if [ ! -d "$root" ]; then
    printf 'readlist.sh: not a directory: %s\n' "$root" >&2
    exit 2
  fi
  if report=$(
    find "$root" -type f -name '*.md' | run_awk -v list="$file" '
      {
        name = $0
        sub(/^.*\//, "", name)
        sub(/\.md$/, "", name)
        count[name]++
      }
      END {
        while ((getline line < list) > 0) {
          split(line, f, "\t")
          want[f[4]] = 1
        }
        close(list)
        for (s in want) {
          n++
          if (!(s in count)) {
            printf "missing: %s\n", s
            bad = 1
          } else if (count[s] > 1) {
            printf "ambiguous: %s\n", s
            bad = 1
          }
        }
        if (!bad) {
          printf "ok: %d stems resolve\n", n
        }
        exit bad
      }'
  ); then
    printf '%s\n' "$report"
  else
    printf '%s\n' "$report" | sort
    return 1
  fi
}

mode=${1-}
case $mode in
  lint | order | hours)
    [ "$#" -eq 2 ] || usage
    [ -f "$2" ] || {
      printf 'readlist.sh: no such file: %s\n' "$2" >&2
      exit 2
    }
    case $mode in
      lint)
        lint "$2"
        ;;
      order)
        check "$2"
        order "$2"
        ;;
      hours)
        check "$2"
        hours "$2"
        ;;
      *) usage ;;
    esac
    ;;
  stems)
    [ "$#" -eq 3 ] || usage
    [ -f "$2" ] || {
      printf 'readlist.sh: no such file: %s\n' "$2" >&2
      exit 2
    }
    check "$2"
    stems "$2" "$3"
    ;;
  *) usage ;;
esac
