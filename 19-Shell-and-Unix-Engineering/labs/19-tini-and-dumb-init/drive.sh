#!/bin/sh
# drive.sh - run a tini-like or dumb-init-like init under the shell under test and report
# what it and its children did, as "key=value" lines.
#
#   drive.sh status  INIT [FLAG...] -- CMD...      run in the foreground, print rc=N
#   drive.sh ignored INIT [FLAG...] -- CMD...      same, with SIGUSR1 ignored where INIT starts
#   drive.sh signal  DIR SIGNAME INIT [FLAG...]    send SIGNAME to INIT, report its rc
#   drive.sh group   DIR WANT INIT [FLAG...]       send TERM; report whether a grandchild survived
#   drive.sh jobctl  DIR SIGNAME INIT [FLAG...]    send a job-control signal; report who stopped
#   drive.sh reap    DIR INIT [FLAG...]            orphan three processes; report their parent and
#                                                  who reaped them
#
# The workloads that INIT supervises are started with the shell under test (LAB_SHELL, default
# sh), so the shell is both the driver and the supervised program, as in a container entrypoint.
# Every background process gets its output redirected to a file, or the bats run would never see
# end of file.

die() {
  printf 'drive.sh: %s\n' "$*" >&2
  exit 2
}

# proc_state PID: R, S, D, T, Z or "gone".
proc_state() {
  if [ -r "/proc/$1/stat" ]; then
    line=
    { read -r line <"/proc/$1/stat"; } 2>/dev/null
    if [ -z "$line" ]; then
      echo gone
      return 0
    fi
    rest=${line##*\) }
    echo "${rest%% *}"
  else
    s=$(ps -o stat= -p "$1" 2>/dev/null) || s=
    if [ -z "$s" ]; then
      echo gone
    else
      echo "${s%"${s#?}"}"
    fi
  fi
}

# proc_ppid PID: the parent pid, or nothing.
proc_ppid() {
  if [ -r "/proc/$1/stat" ]; then
    line=
    { read -r line <"/proc/$1/stat"; } 2>/dev/null
    rest=${line##*\) }
    rest=${rest#* }
    echo "${rest%% *}"
  else
    p=$(ps -o ppid= -p "$1" 2>/dev/null) || p=
    p=${p#"${p%%[! ]*}"}
    echo "${p%"${p##*[! ]}"}"
  fi
}

# proc_comm PID: the command name, without a directory.
proc_comm() {
  if [ -r "/proc/$1/comm" ]; then
    c=
    { read -r c <"/proc/$1/comm"; } 2>/dev/null
    echo "$c"
  else
    c=$(ps -o comm= -p "$1" 2>/dev/null) || c=
    echo "${c##*/}"
  fi
}

# wait_until SECONDS CMD [ARG...]: poll CMD every 0.1 s; succeed as soon as it does.
wait_until() {
  n=$(($1 * 10))
  shift
  until "$@"; do
    n=$((n - 1))
    [ "$n" -gt 0 ] || return 1
    /bin/sleep 0.1
  done
}

file_exists() { [ -e "$1" ]; }
is_dead() {
  st=$(proc_state "$1")
  case $st in gone | Z) return 0 ;; *) return 1 ;; esac
}
is_stopped() {
  st=$(proc_state "$1")
  [ "$st" = T ]
}
has_comm() {
  cm=$(proc_comm "$1")
  [ "$cm" = "$2" ]
}

# The workloads the init supervises, as code for the shell under test: $1 is the pid file, $2 the
# ready file. Each writes its pid, then signals ready; the shell's pid is the init's direct child.
# shellcheck disable=SC2016 # the expansions belong to the shell under test
CODE_SLEEP='echo $$ >"$1"; : >"$2"; exec /bin/sleep 60'
# shellcheck disable=SC2016 # the expansions belong to the shell under test
CODE_GROUP='/bin/sleep 60 & echo $! >"$1.grand"; echo $$ >"$1"; : >"$2"; wait'
# shellcheck disable=SC2016 # the expansions belong to the shell under test
CODE_REAP='( /bin/sleep 2 & echo $! >>"$1.orphans"; /bin/sleep 2 & echo $! >>"$1.orphans"; /bin/sleep 2 & echo $! >>"$1.orphans" ); echo $$ >"$1"; : >"$2"; exec /bin/sleep 4'

# start_init DIR CODE INIT [FLAG...]: start INIT in the background around a workload run by the
# shell under test; sets ipid, cpid (the workload's pid, read from DIR/child.pid) when ready.
start_init() {
  dir=$1
  code=$2
  init=$3
  shift 3
  : >"$dir/child.pid"
  # LAB_SHELL is a command plus optional words, split on purpose; exec ensures $! is INIT itself
  # even in shells (such as yash) that otherwise keep a subshell wrapper around a redirected & job.
  # shellcheck disable=SC2086,SC2248 # intentional word splitting of LAB_SHELL
  { exec "$init" "$@" -- ${LAB_SHELL:-sh} -c "$code" sh "$dir/child.pid" "$dir/ready"; } \
    >"$dir/init.out" 2>"$dir/init.err" </dev/null 3>&- &
  ipid=$!
  if ! wait_until 5 file_exists "$dir/ready"; then
    kill -s KILL "$ipid" 2>/dev/null
    die "workload never signalled ready"
  fi
  read -r cpid <"$dir/child.pid"
}

# stop_init: make sure nothing started by the scenario is left running.
stop_init() {
  kill -s KILL "$ipid" 2>/dev/null
  kill -s KILL "$cpid" 2>/dev/null
  wait "$ipid" 2>/dev/null
  return 0
}

case ${1-} in
  status | ignored)
    mode=$1
    shift
    [ "$mode" = ignored ] && trap '' USR1
    "$@"
    echo "rc=$?"
    ;;
  signal)
    dir=$2
    sig=$3
    shift 3
    start_init "$dir" "$CODE_SLEEP" "$@"
    wait_until 5 has_comm "$cpid" sleep || die "child never became sleep"
    kill -s "$sig" "$ipid"
    if wait_until 5 is_dead "$ipid"; then
      wait "$ipid"
      echo "rc=$?"
    else
      echo "rc=timeout"
    fi
    stop_init
    ;;
  group)
    dir=$2
    want=$3
    shift 3
    start_init "$dir" "$CODE_GROUP" "$@"
    read -r gpid <"$dir/child.pid.grand"
    wait_until 5 has_comm "$gpid" sleep || die "grandchild never became sleep"
    kill -s TERM "$ipid"
    wait_until 5 is_dead "$ipid" || die "init did not exit after TERM"
    wait "$ipid"
    echo "rc=$?"
    if [ "$want" = dead ]; then
      wait_until 5 is_dead "$gpid"
    else
      /bin/sleep 1
    fi
    if is_dead "$gpid"; then echo "grand=dead"; else echo "grand=alive"; fi
    kill -s KILL "$gpid" 2>/dev/null
    stop_init
    ;;
  jobctl)
    dir=$2
    sig=$3
    shift 3
    start_init "$dir" "$CODE_SLEEP" "$@"
    wait_until 5 has_comm "$cpid" sleep || die "child never became sleep"
    kill -s "$sig" "$ipid"
    wait_until 3 is_stopped "$cpid"
    cst=$(proc_state "$cpid")
    ist=$(proc_state "$ipid")
    echo "child=$cst"
    echo "init=$ist"
    stop_init
    ;;
  reap)
    dir=$2
    shift 2
    start_init "$dir" "$CODE_REAP" "$@"
    read -r first <"$dir/child.pid.orphans"
    opp=$(proc_ppid "$first")
    if [ "$opp" = "$ipid" ]; then echo "orphan_parent_is_init=yes"; else echo "orphan_parent_is_init=no"; fi
    # A shell that runs ( ... & ) without forking leaves the job a child of the workload itself.
    if [ "$opp" = "$cpid" ]; then echo "orphan_parent_is_workload=yes"; else echo "orphan_parent_is_workload=no"; fi
    if wait_until 10 is_dead "$ipid"; then
      wait "$ipid"
      echo "rc=$?"
    else
      echo "rc=timeout"
    fi
    reaped=0
    while read -r p; do
      if grep -q "Reaped zombie process with pid=$p\$" "$dir/init.err"; then
        reaped=$((reaped + 1))
      fi
    done <"$dir/child.pid.orphans"
    echo "reaped=$reaped"
    while read -r p; do kill -s KILL "$p" 2>/dev/null; done <"$dir/child.pid.orphans"
    stop_init
    ;;
  *)
    die "usage: drive.sh status|ignored|signal|group|jobctl|reap ..."
    ;;
esac
