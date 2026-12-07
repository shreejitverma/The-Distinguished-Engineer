#!/bin/sh
### BEGIN INIT INFO
# Provides:          labsvc
# Required-Start:    $local_fs $remote_fs $network
# Required-Stop:     $local_fs $remote_fs $network
# Default-Start:     2 3 4 5
# Default-Stop:      0 1 6
# Short-Description: Lab service
# Description:       A model of a classic SysV init script: LSB actions,
#                    a pid file, idempotent start and stop, LSB exit codes.
### END INIT INFO
#
# Usage: initscript.sh {start|stop|restart|try-restart|force-reload|status}
#
# The "daemon" is /bin/sleep so the lab can run anywhere; SVC_BIN replaces it.
# Configuration comes from the environment, as /etc/default/NAME would supply it:
#   SVC_RUNDIR        directory for the pid file (required; exit 6 when unset)
#   SVC_NAME          service name (default labsvc)
#   SVC_BIN           absolute path of the daemon binary (default /bin/sleep)
#   SVC_SECS          argument passed to the daemon (default 300)
#   SVC_COMM          expected process name (default: basename of SVC_BIN)
#   SVC_STOP_TIMEOUT  seconds between SIGTERM and SIGKILL (default 5)
#   SVC_LEAK          1 keeps the caller's stdout and stderr open in the daemon
#   SVC_DEFAULTS      file sourced after the defaults, may redefine svc_run

# Native zsh neither splits unquoted expansions nor tolerates an unmatched glob; sh mode fixes both.
if [ -n "${ZSH_VERSION-}" ]; then
  emulate -R sh
fi

PATH=/usr/bin:/bin
export PATH

svc_name=${SVC_NAME:-labsvc}
SVC_BIN=${SVC_BIN:-/bin/sleep}
SVC_SECS=${SVC_SECS:-300}
SVC_STOP_TIMEOUT=${SVC_STOP_TIMEOUT:-5}
SVC_LEAK=${SVC_LEAK:-0}

# svc_run: replace the daemon subshell with the daemon binary.
svc_run() {
  exec "$SVC_BIN" "$SVC_SECS"
}

if [ -n "${SVC_DEFAULTS-}" ] && [ -r "$SVC_DEFAULTS" ]; then
  # shellcheck source=/dev/null
  . "$SVC_DEFAULTS"
fi
SVC_COMM=${SVC_COMM:-${SVC_BIN##*/}}

if [ -z "${SVC_RUNDIR-}" ]; then
  echo "$svc_name: SVC_RUNDIR is not set" >&2
  exit 6
fi
pidfile=$SVC_RUNDIR/$svc_name.pid

# proc_state PID: print the one-letter state of PID (R, S, Z, ...), or nothing when it does not exist.
proc_state() {
  if [ -r "/proc/$1/status" ]; then
    awk '$1 == "State:" { print $2 }' "/proc/$1/status" 2>/dev/null
  else
    # ps fails for a PID that does not exist, which prints nothing, as documented above.
    ps_stat=$(ps -o stat= -p "$1" 2>/dev/null) || ps_stat=
    [ -z "$ps_stat" ] || printf '%s\n' "$ps_stat" | awk '{ print substr($1, 1, 1) }'
  fi
}

# proc_comm PID: print the name PID was executed under, without any directory.
proc_comm() {
  local_comm=
  if [ -r "/proc/$1/comm" ]; then
    read -r local_comm <"/proc/$1/comm" || :
  else
    local_comm=$(ps -o comm= -p "$1" 2>/dev/null)
  fi
  printf '%s\n' "${local_comm##*/}"
}

# pid_is_service PID: true when PID is alive (not a zombie) and runs the service's binary.
# A bare "kill -0" would say yes for a zombie and for any process that reused a stale PID.
pid_is_service() {
  state=$(proc_state "$1")
  case $state in
    "" | Z | X) return 1 ;;
    *) ;;
  esac
  comm=$(proc_comm "$1")
  [ "$comm" = "$SVC_COMM" ]
}

# read_pid: set pid from the pid file. Return 0 when valid, 1 when there is no file, 2 when it is unusable.
read_pid() {
  pid=
  [ -e "$pidfile" ] || return 1
  [ -r "$pidfile" ] || return 2
  read -r pid <"$pidfile" || :
  case $pid in
    "" | *[!0-9]* | ???????????*)
      pid=
      return 2
      ;;
    *) ;;
  esac
  # PID 0 would make kill address the caller's process group, and PID 1 is init.
  if [ "$pid" -le 1 ]; then
    pid=
    return 2
  fi
  return 0
}

do_status() {
  read_pid
  rc=$?
  case $rc in
    1)
      echo "$svc_name is not running"
      return 3
      ;;
    2)
      echo "$svc_name: pid file $pidfile is unreadable or malformed"
      return 4
      ;;
    *) ;;
  esac
  if pid_is_service "$pid"; then
    echo "$svc_name is running (pid $pid)"
    return 0
  fi
  echo "$svc_name is dead but its pid file exists"
  return 1
}

do_start() {
  if [ ! -x "$SVC_BIN" ]; then
    echo "$svc_name: $SVC_BIN is not installed" >&2
    return 5
  fi
  read_pid
  rc=$?
  if [ "$rc" -eq 0 ] && pid_is_service "$pid"; then
    echo "$svc_name already running (pid $pid)"
    return 0
  fi
  rm -f "$pidfile"
  # The daemon must not keep the caller's descriptors: a caller that reads our stdout
  # until EOF (a pipe, $(...), ssh) would otherwise wait for the daemon to exit.
  # Redirect inside the subshell so yash does not leave an outer job process holding stdout.
  (
    exec </dev/null 3>&-
    if [ "$SVC_LEAK" != 1 ]; then
      exec >/dev/null 2>&1
    fi
    svc_run
  ) &
  pid=$!
  printf '%s\n' "$pid" >"$pidfile.$$" && mv -f "$pidfile.$$" "$pidfile"
  echo "Starting $svc_name: pid $pid"
  return 0
}

do_stop() {
  read_pid
  rc=$?
  if [ "$rc" -ne 0 ] || ! pid_is_service "$pid"; then
    [ "$rc" -eq 1 ] || rm -f "$pidfile"
    echo "$svc_name is not running"
    return 0
  fi
  kill -TERM "$pid" 2>/dev/null
  if sleep 0.1 2>/dev/null; then
    per=10
  else
    per=1
  fi
  limit=$((SVC_STOP_TIMEOUT * per))
  ticks=0
  killed=0
  while pid_is_service "$pid"; do
    if [ "$ticks" -ge "$limit" ] && [ "$killed" -eq 0 ]; then
      echo "$svc_name did not stop after ${SVC_STOP_TIMEOUT}s, sending SIGKILL"
      kill -KILL "$pid" 2>/dev/null
      killed=1
    fi
    if [ "$ticks" -ge $((limit + 5 * per)) ]; then
      echo "$svc_name: pid $pid survived SIGKILL" >&2
      return 1
    fi
    if [ "$per" -eq 10 ]; then sleep 0.1; else sleep 1; fi
    ticks=$((ticks + 1))
  done
  rm -f "$pidfile"
  echo "Stopped $svc_name"
  return 0
}

do_restart() {
  do_stop || return $?
  do_start
}

do_try_restart() {
  read_pid
  rc=$?
  if [ "$rc" -eq 0 ] && pid_is_service "$pid"; then
    do_restart
  else
    return 0
  fi
}

case ${1-} in
  start) do_start ;;
  stop) do_stop ;;
  restart | force-reload) do_restart ;;
  try-restart) do_try_restart ;;
  status) do_status ;;
  reload)
    echo "$svc_name: reload is not implemented" >&2
    exit 3
    ;;
  *)
    echo "Usage: $0 {start|stop|restart|try-restart|force-reload|status}" >&2
    exit 2
    ;;
esac
exit $?
