#!/bin/sh
# psdemo.sh: induce one process state, then report what ps (and /proc on Linux) say about it.
# Usage: psdemo.sh MODE [NAME]
#   flavor                             print procps, busybox, or macos
#   sleeping | running | stopped | zombie
#                                      key=value lines: mode, state (first character of STAT), stat, comm
#   continued                          SIGSTOP then SIGCONT: stopped=T resumed=S
#   named NAME                         run a script called NAME; ps and /proc/PID/stat views of it
#   title                              argv rewrite by ps_probe (needs PS_PROBE): comm versus args
#   vfork                              vfork parent state from ps_probe (needs PS_PROBE)
# Every process it starts is killed on exit; scratch files live in a mktemp -d directory.

ps_flavor() {
  v=$(ps --version 2>&1)
  case $v in
    *procps*)
      echo procps
      return
      ;;
    *) ;;
  esac
  v=$(ps --help 2>&1)
  case $v in
    *BusyBox*)
      echo busybox
      return
      ;;
    *) ;;
  esac
  v=$(uname -s)
  case $v in
    Darwin) echo macos ;;
    *) echo unknown ;;
  esac
}

# ps_col PID COLUMN: print COLUMN of PID with leading and trailing blanks trimmed, or nothing if PID is gone.
# -A, -o and the pid column are the portable subset; BusyBox ps has no -p, so select with awk.
ps_col() {
  ps -A -o "pid,$2" | awk -v p="$1" '$1 == p { $1 = ""; sub(/^ +/, ""); sub(/ +$/, ""); print }'
}

# wait_state PID CHAR: poll for up to 5 s until the first character of STAT is CHAR.
wait_state() {
  n=50
  while [ "$n" -gt 0 ]; do
    s=$(ps_col "$1" stat)
    case $s in
      "$2"*)
        last_stat=$s
        return 0
        ;;
      *) ;;
    esac
    sleep 0.1
    n=$((n - 1))
  done
  echo "timeout waiting for state $2, last stat=$s" >&2
  return 1
}

# wait_args PID PREFIX: poll for up to 5 s until the args column of PID starts with PREFIX.
# BusyBox prints "{comm} " before args when the basename of argv[0] differs from comm, so allow that too.
wait_args() {
  n=50
  while [ "$n" -gt 0 ]; do
    s=$(ps_col "$1" args)
    case $s in
      "$2"* | "{"*"} $2"*) return 0 ;;
      *) ;;
    esac
    sleep 0.1
    n=$((n - 1))
  done
  echo "timeout waiting for args $2, last args=$s" >&2
  return 1
}

cleanup() {
  # shellcheck disable=SC2086,SC2248 # pids is a space-separated list of numbers, split on purpose
  for p in $pids; do
    kill -KILL "$p" 2>/dev/null
    { wait "$p"; } 2>/dev/null
  done
  rm -rf "$tmp"
}

report() { # report MODE PID: the STAT that wait_state last saw, and the comm column now
  c=$(ps_col "$2" comm)
  printf 'mode=%s\nstate=%s\nstat=%s\ncomm=%s\n' "$1" "${last_stat%"${last_stat#?}"}" "$last_stat" "$c"
}

mode=$1
if [ "$mode" = flavor ]; then
  ps_flavor
  exit 0
fi

pids=
tmp=$(mktemp -d "${TMPDIR:-/tmp}/psdemo.XXXXXX") || exit 1
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

case $mode in
  sleeping)
    /bin/sleep 30 &
    pid=$!
    pids=$pid
    wait_args "$pid" /bin/sleep || exit 1
    wait_state "$pid" S || exit 1
    report "$mode" "$pid"
    ;;
  running)
    /bin/sh -c 'while :; do :; done' &
    pid=$!
    pids=$pid
    wait_state "$pid" R || exit 1
    report "$mode" "$pid"
    ;;
  stopped)
    /bin/sleep 30 &
    pid=$!
    pids=$pid
    wait_args "$pid" /bin/sleep || exit 1
    kill -STOP "$pid"
    wait_state "$pid" T || exit 1
    report "$mode" "$pid"
    ;;
  continued)
    /bin/sleep 30 &
    pid=$!
    pids=$pid
    wait_args "$pid" /bin/sleep || exit 1
    kill -STOP "$pid"
    wait_state "$pid" T || exit 1
    printf 'stopped=T\n'
    kill -CONT "$pid"
    wait_state "$pid" S || exit 1
    printf 'resumed=S\n'
    ;;
  zombie)
    # The inner shell backgrounds a child, prints its pid, then execs sleep, which never waits for it.
    sh -c '/bin/sleep 0 & echo $!; exec /bin/sleep 30' >"$tmp/zpid" &
    parent=$!
    pids=$parent
    n=50
    while [ ! -s "$tmp/zpid" ] && [ "$n" -gt 0 ]; do
      sleep 0.1
      n=$((n - 1))
    done
    child=$(cat "$tmp/zpid")
    wait_state "$child" Z || exit 1
    report "$mode" "$child"
    args=$(ps_col "$child" args) || exit 1
    printf 'args=%s\n' "$args"
    ;;
  named)
    script=$tmp/$2
    # The script blocks in open(2) on a FIFO nobody writes to, so it stays in one state: S.
    mkfifo "$tmp/fifo" || exit 1
    # shellcheck disable=SC2016 # the script text is written literally; "$1" belongs to the script
    printf '#!/bin/sh\nread -r x <"$1"\n' >"$script"
    chmod +x "$script"
    "$script" "$tmp/fifo" &
    pid=$!
    pids=$pid
    wait_state "$pid" S || exit 1
    c=$(ps_col "$pid" comm)
    printf 'ps_state=%s\nps_comm=%s\n' "${last_stat%"${last_stat#?}"}" "$c"
    if [ -r "/proc/$pid/stat" ]; then
      IFS= read -r line <"/proc/$pid/stat"
      rest=${line##*") "} # strip through the LAST ") ": comm may contain ") "; the quotes keep ksh93u+ 2012 parsing
      printf 'proc_state=%s\n' "${rest%% *}"
      naive=$(awk '{ print $3 }' "/proc/$pid/stat")
      printf 'naive_state=%s\n' "$naive"
      IFS= read -r kcomm <"/proc/$pid/comm"
      printf 'proc_comm=%s\n' "$kcomm"
    else
      printf 'proc_state=n/a\nnaive_state=n/a\nproc_comm=n/a\n'
    fi
    ;;
  title)
    "$PS_PROBE" title 5 &
    pid=$!
    pids=$pid
    wait_args "$pid" RENAMED-TITLE || exit 1
    c=$(ps_col "$pid" comm)
    a=$(ps_col "$pid" args)
    printf 'ps_comm=%s\nps_args=%s\n' "$c" "$a"
    if [ -r "/proc/$pid/comm" ]; then
      IFS= read -r kcomm <"/proc/$pid/comm"
      printf 'proc_comm=%s\n' "$kcomm"
    else
      printf 'proc_comm=n/a\n'
    fi
    ;;
  vfork)
    "$PS_PROBE" vfork 5 &
    pid=$!
    pids=$pid
    sleep 1
    kid=$(ps -A -o pid,ppid | awk -v p="$pid" '$2 == p { print $1 }')
    pids="$kid $pid"
    s=$(ps_col "$pid" stat)
    printf 'parent_stat=%s\n' "$s"
    ;;
  *)
    echo "usage: psdemo.sh MODE" >&2
    exit 2
    ;;
esac
