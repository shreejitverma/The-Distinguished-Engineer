#!/bin/sh
# tcpstates.sh: normalize TCP socket listings from /proc/net/tcp, ss, and BSD netstat.
#
#   tcpstates.sh name HEX              Linux sk_state code (as in /proc/net/tcp) -> state name
#   tcpstates.sh canon NAME            a spelling used by ss, netstat, or net-tools -> state name
#   tcpstates.sh rows SOURCE [FILE]    raw listing (stdin or FILE) -> "STATE LPORT RPORT RECVQ SENDQ" rows
#   tcpstates.sh snapshot SOURCE       run the live tool for SOURCE, then do the same as rows
#   tcpstates.sh count [FILE]          rows (stdin or FILE) -> "COUNT STATE" histogram
#
# SOURCE is proc (/proc/net/tcp), ss (ss -H -tan), or netstat (netstat -an -p tcp).
# The canonical names are the Linux names in include/net/tcp_states.h without the TCP_ prefix.
# AWK overrides the awk used (it may be two words, such as "busybox awk");
# the programs stay inside the POSIX awk subset.

# shellcheck disable=SC2016,SC2086,SC2248 # awk programs are not shell; $AWK is unquoted so "busybox awk" splits into two words
AWK=${AWK:-awk}

# Shared awk prelude: state names indexed by Linux sk_state value, hex decoding, canonical spellings.
PRELUDE='
function init() {
  split("ESTABLISHED SYN_SENT SYN_RECV FIN_WAIT1 FIN_WAIT2 TIME_WAIT CLOSE CLOSE_WAIT LAST_ACK LISTEN CLOSING NEW_SYN_RECV BOUND_INACTIVE", NAMES, " ")
}
function hex(s,   i, n, c) {
  n = 0
  s = toupper(s)
  for (i = 1; i <= length(s); i++) {
    c = index("0123456789ABCDEF", substr(s, i, 1))
    if (c == 0) return -1
    n = n * 16 + c - 1
  }
  return n
}
function hexname(s,   v) {
  v = hex(s)
  if (v < 1 || v > 13) return "UNKNOWN"
  return NAMES[v]
}
function canon(s,   u) {
  u = toupper(s)
  gsub(/-/, "_", u)
  if (u == "ESTAB") return "ESTABLISHED"
  if (u == "UNCONN" || u == "CLOSED") return "CLOSE"
  if (u == "SYN_RCVD") return "SYN_RECV"
  if (u == "FIN_WAIT_1") return "FIN_WAIT1"
  if (u == "FIN_WAIT_2") return "FIN_WAIT2"
  return u
}
function port(s, sep,   n, a) {
  n = split(s, a, sep)
  return (a[n] ~ /^[0-9]+$/) ? a[n] : 0
}
'

usage() {
  echo "usage: tcpstates.sh name HEX | canon NAME | rows SOURCE [FILE] | snapshot SOURCE | count [FILE]" >&2
  exit 2
}

# rows SOURCE [FILE...]: normalize one raw listing; reads stdin when no FILE is given.
rows() {
  src=$1
  shift
  case $src in
    proc)
      # Columns per tcp4_seq_show in net/ipv4/tcp_ipv4.c: sl local rem st tx_queue:rx_queue ...
      $AWK "$PRELUDE"'
        BEGIN { init() }
        $1 ~ /^[0-9]+:$/ {
          split($2, l, ":"); split($3, r, ":"); split($5, q, ":")
          printf "%s %d %d %.0f %.0f\n", hexname($4), hex(l[2]), hex(r[2]), hex(q[2]), hex(q[1])
        }' "$@"
      ;;
    ss)
      # ss -H -tan: State Recv-Q Send-Q Local:Port Peer:Port [process]
      $AWK "$PRELUDE"'
        NF >= 5 { printf "%s %s %s %s %s\n", canon($1), port($4, ":"), port($5, ":"), $2, $3 }' "$@"
      ;;
    netstat)
      # BSD netstat -an -p tcp: Proto Recv-Q Send-Q Local Foreign (state), ports after the last dot
      $AWK "$PRELUDE"'
        $1 ~ /^tcp/ && NF >= 6 { printf "%s %s %s %s %s\n", canon($NF), port($4, "[.]"), port($5, "[.]"), $2, $3 }' "$@"
      ;;
    *) usage ;;
  esac
}

case ${1-} in
  name)
    [ $# -eq 2 ] || usage
    $AWK -v h="$2" "$PRELUDE"'BEGIN { init(); print hexname(h) }'
    ;;
  canon)
    [ $# -eq 2 ] || usage
    $AWK -v n="$2" "$PRELUDE"'BEGIN { print canon(n) }'
    ;;
  rows)
    [ $# -ge 2 ] || usage
    shift
    rows "$@"
    ;;
  snapshot)
    [ $# -eq 2 ] || usage
    case $2 in
      proc) rows proc /proc/net/tcp ;;
      ss) ss -H -tan | rows ss ;;
      netstat) netstat -an -p tcp | rows netstat ;;
      *) usage ;;
    esac
    ;;
  count)
    shift
    $AWK '{ n[$1]++ } END { for (s in n) printf "%d %s\n", n[s], s }' "$@" | sort -k2
    ;;
  *) usage ;;
esac
