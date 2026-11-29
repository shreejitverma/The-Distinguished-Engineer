#!/bin/sh
# fanout-one: run the remote command on ONE host, record the outcome, and always exit 0.
# Exiting 0 matters: xargs aborts the whole fleet when a child exits 255, which is exactly what
# ssh exits when it cannot connect. The outcome goes into "$FANOUT_DIR/HOST.res" instead.
# Usage (internal, called by fanout.sh through xargs): fanout-one.sh HOST
# Environment: FANOUT_DIR, FANOUT_CMD, FANOUT_SSH, FANOUT_CONNECT_TIMEOUT, FANOUT_TICKS.
host=$1
base=$FANOUT_DIR/$host
timed_out=0

# The runner subshell starts ssh, publishes its pid, waits for it, and publishes its status.
# Polling for the status file instead of kill -0 on the pid matters: a finished but unreaped
# child is a zombie, kill -0 succeeds on a zombie, and a shell that reaps lazily would then
# report a timeout for every fast host.
# The subshell stderr goes to /dev/null because bash 3.2 prints a "Terminated" job notice there
# when the command it started was killed by the deadline; ssh own stderr is captured below.
# -n: stdin from /dev/null, so ssh cannot swallow the host list; -T: no remote pty.
# BatchMode: never prompt; ConnectTimeout bounds the TCP connect and key exchange only.
# "--" ends option parsing so a host can never be read as an ssh option.
(
  "$FANOUT_SSH" -n -T -o BatchMode=yes -o "ConnectTimeout=$FANOUT_CONNECT_TIMEOUT" \
    -- "$host" "$FANOUT_CMD" >"$base.out" 2>"$base.err" </dev/null &
  echo "$!" >"$base.pid"
  wait "$!"
  echo "$?" >"$base.rc"
) 2>/dev/null &
runner=$!

# Deadline in 0.1 s ticks. No ssh option bounds how long a running command may take, so the
# caller does. The loop spawns no helper, so no sleeping process can outlive this script.
ticks=0
while [ ! -e "$base.rc" ]; do
  if [ "$FANOUT_TICKS" -gt 0 ] && [ "$ticks" -ge "$FANOUT_TICKS" ] && [ -s "$base.pid" ]; then
    read -r target <"$base.pid"
    timed_out=1
    kill "$target" 2>/dev/null
    break
  fi
  /bin/sleep 0.1
  ticks=$((ticks + 1))
done
wait "$runner"
read -r rc <"$base.rc"

# The numeric status of a killed job is shell-specific (128+N, 256+N or 384+N), so a timeout is
# recorded from the flag, never from the number.
if [ "$timed_out" -eq 1 ]; then
  echo "timeout 0" >"$base.res"
elif [ "$rc" -eq 0 ]; then
  echo "ok 0" >"$base.res"
elif [ "$rc" -eq 255 ]; then
  echo "unreachable 255" >"$base.res"
else
  echo "failed $rc" >"$base.res"
fi
exit 0
