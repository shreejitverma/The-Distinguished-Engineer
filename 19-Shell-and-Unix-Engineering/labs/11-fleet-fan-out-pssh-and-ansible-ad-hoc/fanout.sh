#!/bin/sh
# fanout: run one command on many hosts over ssh with bounded parallelism and a per-host verdict.
# A teaching model of pssh and "ansible -m command": a worker pool (xargs -P), one result file
# per host, output printed in host-file order, and an exit status that is a set of bit flags.
#
# Usage: fanout.sh [-j JOBS] [-t SECONDS] [-n] -d DIR -f HOSTFILE -- COMMAND [ARG...]
#   -j JOBS     concurrent ssh processes (default 8)
#   -t SECONDS  per-host limit on a running command (default 0 = none)
#   -n          dry run: print the ssh line for each host and run nothing
#   -d DIR      results directory; created here, must not exist yet
#   -f HOSTFILE one host per line, "[user@]host"; "#" starts a comment; duplicates run once
# The command words are joined with single spaces and parsed again by the remote shell, exactly
# as ssh(1) and pssh do, so quote for TWO shells.
# Environment: FANOUT_SSH (default ssh), FANOUT_WORKER (default fanout-one.sh next to this file).
# Exit status: 0 all ok, else the OR of 1 (no result recorded), 2 (a command failed),
# 4 (host unreachable or exit 255), 8 (timeout); 64 for a usage error or an unsafe host name.

# $0 is the function name inside a native zsh function, so capture the directory here.
case $0 in
  */*) here=${0%/*} ;;
  *) here=. ;;
esac

die() {
  printf 'fanout: %s\n' "$1" >&2
  exit 64
}

# sq STRING: print STRING single-quoted for a POSIX shell.
sq() {
  sq_rest=$1
  sq_out=
  while :; do
    case $sq_rest in
      *\'*)
        sq_out=$sq_out${sq_rest%%\'*}"'\\''"
        sq_rest=${sq_rest#*\'}
        ;;
      *) break ;;
    esac
  done
  printf "'%s'" "$sq_out$sq_rest"
}

jobs=8
limit=0
dry=0
dir=
hostfile=
while getopts j:t:nd:f: opt; do
  case $opt in
    j) jobs=$OPTARG ;;
    t) limit=$OPTARG ;;
    n) dry=1 ;;
    d) dir=$OPTARG ;;
    f) hostfile=$OPTARG ;;
    *) die "bad option" ;;
  esac
done
shift $((OPTIND - 1))

case $jobs in
  "" | *[!0-9]* | 0) die "-j needs a positive integer" ;;
  *) ;;
esac
case $limit in
  "" | *[!0-9]*) die "-t needs a non-negative integer" ;;
  *) ;;
esac
[ -n "$dir" ] || die "-d DIR is required"
[ -n "$hostfile" ] || die "-f HOSTFILE is required"
[ -r "$hostfile" ] || die "cannot read $hostfile"
[ "$#" -gt 0 ] || die "no command given (put it after --)"
cmd=$*

# Read the host file: drop comments and blanks, validate every name, keep first occurrences.
hosts=
while IFS= read -r line || [ -n "$line" ]; do
  line=${line%%#*}
  # trim leading and trailing blanks
  while :; do
    case $line in
      [' 	']*) line=${line#?} ;;
      *[' 	']) line=${line%?} ;;
      *) break ;;
    esac
  done
  [ -n "$line" ] || continue
  case $line in
    -* | *[!A-Za-z0-9._@-]*) die "unsafe host name: $line" ;;
    *) ;;
  esac
  case "
$hosts
" in
    *"
$line
"*) continue ;;
    *) ;;
  esac
  hosts=$hosts${hosts:+"
"}$line
done <"$hostfile"
[ -n "$hosts" ] || die "no hosts in $hostfile"

ssh=${FANOUT_SSH:-ssh}
connect_timeout=10
if [ "$dry" -eq 1 ]; then
  quoted=$(sq "$cmd")
  printf '%s\n' "$hosts" | while IFS= read -r host; do
    printf '%s: %s -n -T -o BatchMode=yes -o ConnectTimeout=%s -- %s %s\n' "$host" "$ssh" "$connect_timeout" "$host" "$quoted"
  done
  exit 0
fi

mkdir "$dir" 2>/dev/null || die "cannot create $dir"
FANOUT_DIR=$dir
FANOUT_CMD=$cmd
FANOUT_SSH=$ssh
FANOUT_CONNECT_TIMEOUT=$connect_timeout
FANOUT_TICKS=$((limit * 10))
export FANOUT_DIR FANOUT_CMD FANOUT_SSH FANOUT_CONNECT_TIMEOUT FANOUT_TICKS

# xargs -P is not in POSIX.1-2024 (it runs utilities one at a time), but GNU, BSD and BusyBox
# all provide it. The worker always exits 0, so xargs never aborts on an ssh exit of 255.
printf '%s\n' "$hosts" | xargs -n 1 -P "$jobs" "${FANOUT_WORKER:-$here/fanout-one.sh}"

ok=0 failed=0 unreachable=0 timeout=0 missing=0 total=0
flags=0
while IFS= read -r host; do
  total=$((total + 1))
  if [ -s "$dir/$host.res" ]; then
    read -r verdict rc <"$dir/$host.res"
  else
    verdict=no-result
    rc=-
  fi
  case $verdict in
    ok)
      ok=$((ok + 1))
      printf '%s [ok]\n' "$host"
      ;;
    failed)
      failed=$((failed + 1))
      flags=$((flags | 2))
      printf '%s [failed rc=%s]\n' "$host" "$rc"
      ;;
    unreachable)
      unreachable=$((unreachable + 1))
      flags=$((flags | 4))
      printf '%s [unreachable rc=%s]\n' "$host" "$rc"
      ;;
    timeout)
      timeout=$((timeout + 1))
      flags=$((flags | 8))
      printf '%s [timeout]\n' "$host"
      ;;
    *)
      missing=$((missing + 1))
      flags=$((flags | 1))
      printf '%s [no-result]\n' "$host"
      ;;
  esac
  if [ -f "$dir/$host.out" ]; then
    while IFS= read -r text || [ -n "$text" ]; do
      printf '%s: %s\n' "$host" "$text"
    done <"$dir/$host.out"
  fi
  if [ -f "$dir/$host.err" ]; then
    while IFS= read -r text || [ -n "$text" ]; do
      printf '%s (stderr): %s\n' "$host" "$text"
    done <"$dir/$host.err"
  fi
done <<EOT
$hosts
EOT
printf 'summary ok=%s failed=%s unreachable=%s timeout=%s no-result=%s total=%s\n' \
  "$ok" "$failed" "$unreachable" "$timeout" "$missing" "$total"
exit "$flags"
