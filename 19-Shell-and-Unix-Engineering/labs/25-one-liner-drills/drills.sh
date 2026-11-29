#!/bin/sh
# drills.sh MODE [ARG...]: the one-liners from the note One Liner Drills, one mode each.
# Every mode is a single pipeline (or loop) so the tests can attack it with the inputs an interviewer would.
# AWK names the awk under test (default awk); LC_ALL is pinned to C so sort order is byte order.
# Usage: drills.sh wordfreq N < text
#        drills.sh MODE [ARG...] < input
# shellcheck disable=SC2016 # awk programs are single-quoted on purpose
LC_ALL=C
export LC_ALL
AWK=${AWK:-awk}

# run_awk ARG...: run the awk named by AWK, which may be two words such as "busybox awk" (eval splits it in every shell, native zsh included).
run_awk() {
  eval "$AWK \"\$@\""
}

mode=${1-}
if [ "$#" -gt 0 ]; then shift; fi

# need_count VALUE: exit 2 unless VALUE is a non-empty string of digits (it is spliced into a sed script).
need_count() {
  case ${1-} in
    '' | *[!0-9]*)
      echo "drills.sh: need a count, got '${1-}'" >&2
      exit 2
      ;;
    *) ;;
  esac
}

case $mode in
  wordfreq)
    need_count "${1-}"
    tr '[:upper:]' '[:lower:]' | tr -cs '[:lower:]' '\n' | sed '/^$/d' | sort | uniq -c | sort -k1,1nr -k2,2 | head -n "$1" | sed 's/^ *//'
    ;;
  uniq-raw) uniq -c ;;
  sort-plain) sort ;;
  tie-rn) sort -rn ;;
  tie-key) sort -k1,1nr ;;
  dedupe) run_awk '!seen[$0]++' ;;
  sumlast) run_awk '{ s += $NF } END { print s + 0 }' ;;
  sumlast-naive) run_awk '{ s += $NF } END { print s }' ;;
  reverse) sed -n '1!G;h;$p' ;;
  joincsv) paste -s -d, - ;;
  exclude-naive) run_awk 'NR == FNR { a[$1]; next } !($1 in a)' "$1" "$2" ;;
  exclude) run_awk 'FILENAME == ARGV[1] { a[$1]; next } !($1 in a)' "$1" "$2" ;;
  groupsum) run_awk -F, '{ s[$1] += $2 } END { for (k in s) print k "," s[k] }' | sort ;;
  transpose) run_awk '{ for (i = 1; i <= NF; i++) a[i] = a[i] (NR > 1 ? " " : "") $i; if (NF > n) n = NF } END { for (i = 1; i <= n; i++) print a[i] }' ;;
  bigfiles-naive) (cd "$1" && find . -type f -print0 | xargs -0 -n 3 wc -c | sort -rn | head -n "$2" | sed 's/^ *//') ;;
  bigfiles) (cd "$1" && find . -type f -print0 | xargs -0 -n 3 wc -c | sed '/^ *[0-9][0-9]* total$/d' | sort -rn | head -n "$2" | sed 's/^ *//') ;;
  psgrep) grep '[f]oo' ;;
  rename-ext)
    cd "$1" || exit 1
    ext=.$2
    new=.$3
    for f in *"$ext"; do
      [ -e "$f" ] || [ -L "$f" ] || continue
      base=${f%"$ext"}
      mv -- "$f" "$base$new"
    done
    ;;
  count-pipe)
    n=0
    # shellcheck disable=SC2030,SC2031 # the lost update is the point of the drill
    printf 'a\nb\nc\n' | while read -r _; do n=$((n + 1)); done
    # shellcheck disable=SC2031 # reads the parent's n, which the pipeline stage never updated
    echo "$n"
    ;;
  count-redirect)
    n=0
    while read -r _; do n=$((n + 1)); done <"$1"
    echo "$n"
    ;;
  nth)
    need_count "${1-}"
    sed -n "${1}p;${1}q"
    ;;
  last) sed -n '$p' ;;
  butlast) sed '$d' ;;
  butfirst) tail -n +2 ;;
  head-neg) head -n -1 ;;
  tail-r) tail -r ;;
  cut2) cut -d' ' -f2 ;;
  awk2) run_awk '{ print $2 }' ;;
  early-exit)
    # The producer writes about 1.3 MB, far above any pipe capacity, then creates the marker file.
    # If head closes the pipe first, the producer dies on SIGPIPE or EPIPE and the marker never appears.
    run_awk -v marker="$1" 'BEGIN { for (i = 1; i <= 200000; i++) print i; print "done" > marker; close(marker) }' | head -n 1
    ;;
  xargs-r) xargs -r echo ran ;;
  *)
    echo "usage: drills.sh MODE [ARG...]" >&2
    exit 2
    ;;
esac
