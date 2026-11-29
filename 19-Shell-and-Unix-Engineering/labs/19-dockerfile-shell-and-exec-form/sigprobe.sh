#!/bin/sh
# sigprobe.sh MODE DIR RT SHELL [SHELL_ARG...]
# Start rt idle the way a container runtime starts a container's main process, send SIGTERM to
# the process the runtime started (what docker stop does to PID 1), and report what happened.
# MODE is how the command is launched:
#   exec        the runtime execs rt idle directly (exec form)
#   shell       SHELL -c 'rt idle OUT' (shell form, one command)
#   shell-list  SHELL -c 'rt argv warmup; rt idle OUT' (shell form, two commands)
#   shell-exec  SHELL -c 'exec rt idle OUT' (shell form with the exec prefix)
# Prints three lines, each computed from what rt idle reported about itself:
#   app_is_launched_pid=yes|no          the app's pid is the pid the runtime started
#   app_parent_is_launched_pid=yes|no   the app's parent is the pid the runtime started
#   app_got_term=yes|no                 the app caught the SIGTERM that was sent to that pid
mode=$1
dir=$2
rt=$3
shift 3
out=$dir/idle.out
case $mode in
  exec) "$rt" idle "$out" & ;;
  shell) "$@" -c "'$rt' idle '$out'" & ;;
  shell-list) "$@" -c "'$rt' argv warmup >/dev/null; '$rt' idle '$out'" & ;;
  shell-exec) "$@" -c "exec '$rt' idle '$out'" & ;;
  *)
    echo "sigprobe: bad mode: $mode" >&2
    exit 2
    ;;
esac
launched=$!
tries=0
while [ ! -s "$out" ]; do
  tries=$((tries + 1))
  if [ "$tries" -gt 300 ]; then
    echo "sigprobe: rt idle never started" >&2
    kill "$launched" 2>/dev/null
    exit 1
  fi
  sleep 0.1
done
read -r app_pid app_ppid <"$out"
kill -TERM "$launched"
# Give the signal time to land; a 1 s margin covers a stalled CI runner.
sleep 1
if [ "$app_pid" = "$launched" ]; then
  echo app_is_launched_pid=yes
else
  echo app_is_launched_pid=no
fi
if [ "$app_ppid" = "$launched" ]; then
  echo app_parent_is_launched_pid=yes
else
  echo app_parent_is_launched_pid=no
fi
if [ -s "$out.term" ]; then
  echo app_got_term=yes
else
  echo app_got_term=no
fi
# Clean up: end the app if SIGTERM never reached it, then reap the launched pid.
kill -TERM "$app_pid" 2>/dev/null
{ wait "$launched"; } 2>/dev/null
exit 0
