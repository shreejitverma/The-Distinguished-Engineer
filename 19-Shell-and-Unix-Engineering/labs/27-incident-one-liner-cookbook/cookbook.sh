#!/bin/sh
# cookbook.sh: the incident one-liners from the note, one mode each.
# Every mode reads its input, writes only to standard output, and leaves no files behind.
# Usage: cookbook.sh MODE [ARG...]
#   topn FIELD N        stdin: the N most frequent values of one field
#   status              stdin: HTTP status histogram of a combined-format access log
#   pct P               stdin: nearest-rank percentile P (1-100) of numbers
#   mean                stdin: arithmetic mean of numbers
#   bucket LEN          stdin: lines per LEN-character prefix of field 1 (a timestamp)
#   tcpstates FILE...   TCP state histogram of /proc/net/tcp-format files
#   listen FILE...      listening ports (port, uid, inode) of /proc/net/tcp-format files
#   deleted [PID]       open files whose directory entry is gone (Linux /proc only)
#   recent REF DIR      regular files under DIR modified after file REF
#   bigger BLOCKS DIR   regular files under DIR larger than BLOCKS 512-byte blocks
#   sizes DIR N         the N largest entries directly under DIR, dotfiles included
#   epoch SECONDS       seconds since the epoch as UTC, on GNU, BusyBox, and BSD date
#   added OLD NEW       lines present in NEW and absent from OLD
#   sanitize            stdin: delete control characters except tab and newline

usage() {
  printf 'usage: %s MODE [ARG...]\n' "$0" >&2
  exit 2
}

# rank N: order "COUNT VALUE" lines by count descending, then by value in byte order, keep N.
rank() {
  LC_ALL=C sort -k1,1nr -k2 | head -n "$1"
}

# isnum VALUE: succeed if VALUE is a non-empty string of decimal digits.
isnum() {
  case $1 in
    '' | *[!0-9]*) return 1 ;;
    *) return 0 ;;
  esac
}

# Shared awk code: hex() decodes the uppercase hexadecimal that /proc/net/tcp prints.
HEX='function hex(s, i, n) { s = toupper(s); n = 0; for (i = 1; i <= length(s); i++) n = n * 16 + index("0123456789ABCDEF", substr(s, i, 1)) - 1; return n }'

mode=${1-}
[ "$#" -gt 0 ] && shift

case $mode in
  topn)
    if ! isnum "${1-}" || ! isnum "${2-}"; then usage; fi
    awk -v k="$1" '{ c[$k]++ } END { for (v in c) print c[v], v }' | rank "$2"
    ;;
  status)
    awk '{ gsub(/\\\\/, "_"); gsub(/\\"/, "_"); split($0, f, "\""); split(f[3], r, " "); c[r[1]]++ } END { for (v in c) print c[v], v }' | rank 20
    ;;
  pct)
    isnum "${1-}" || usage
    LC_ALL=C sort -n | awk -v p="$1" '{ v[NR] = $1 } END { if (NR == 0) { print "pct: no input" | "cat 1>&2"; close("cat 1>&2"); exit 1 } i = int((NR * p + 99) / 100); if (i < 1) i = 1; if (i > NR) i = NR; print v[i] }'
    ;;
  mean)
    awk '{ s += $1 } END { if (NR == 0) exit 1; printf "%.1f\n", s / NR }'
    ;;
  bucket)
    isnum "${1-}" || usage
    awk -v n="$1" '{ c[substr($1, 1, n)]++ } END { for (b in c) print b, c[b] }' | LC_ALL=C sort
    ;;
  tcpstates)
    awk "$HEX"'
      BEGIN { split("ESTABLISHED SYN_SENT SYN_RECV FIN_WAIT1 FIN_WAIT2 TIME_WAIT CLOSE CLOSE_WAIT LAST_ACK LISTEN CLOSING NEW_SYN_RECV", name, " ") }
      FNR > 1 { s = hex($4); c[(s in name) ? name[s] : "UNKNOWN_" $4]++ }
      END { for (v in c) print c[v], v }' "$@" | rank 20
    ;;
  listen)
    awk "$HEX"'
      FNR > 1 && $4 == "0A" { split($2, a, ":"); print hex(a[2]), $8, $10 }' "$@" | LC_ALL=C sort -n | uniq
    ;;
  deleted)
    pid=${1:-$$}
    isnum "$pid" || usage
    if [ ! -d "/proc/$pid/fd" ]; then
      printf 'deleted: no /proc/%s/fd on this system\n' "$pid" >&2
      exit 2
    fi
    for f in /proc/"$pid"/fd/*; do
      target=$(readlink "$f") || continue
      case $target in
        *' (deleted)')
          # shellcheck disable=SC2012 # a magic link has no POSIX find equivalent for its link count
          long=$(ls -lL "$f") || continue
          links=$(printf '%s\n' "$long" | awk '{ print $2 }')
          printf '%s\t%s\t%s\n' "${f##*/}" "$links" "$target"
          ;;
        *) ;;
      esac
    done
    ;;
  recent)
    [ "$#" -eq 2 ] || usage
    find "$2" -type f -newer "$1" | LC_ALL=C sort
    ;;
  bigger)
    if ! isnum "${1-}" || [ "$#" -ne 2 ]; then usage; fi
    find "$2" -type f -size +"$1" | LC_ALL=C sort
    ;;
  sizes)
    if ! isnum "${2-}" || [ ! -d "${1-}" ]; then usage; fi
    (cd "$1" && find . ! -name . -prune -exec du -skx {} +) | rank "$2"
    ;;
  epoch)
    isnum "${1-}" || usage
    date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ
    ;;
  added)
    [ "$#" -eq 2 ] || usage
    tmp=$(mktemp -d) || exit 1
    LC_ALL=C sort -u "$1" >"$tmp/old"
    LC_ALL=C sort -u "$2" >"$tmp/new"
    LC_ALL=C comm -13 "$tmp/old" "$tmp/new"
    rc=$?
    rm -rf -- "$tmp"
    exit "$rc"
    ;;
  sanitize)
    LC_ALL=C tr -d '\000-\010\013-\037\177'
    ;;
  *) usage ;;
esac
