#!/bin/sh
# fake-ssh: a stand-in for ssh(1) that models the documented behavior the lab depends on.
# It parses ssh-style options, finds the host, joins the remaining words with single spaces the
# way ssh does, and "executes" the result with sh -c. The host name picks the behavior:
#   down*    connection refused: stderr message, exit 255 (ssh exits 255 on its own errors)
#   denied*  authentication failure: stderr message, exit 255
#   hang*    blocks for 30 s with its pid recorded (exec, so a kill reaches the sleeper)
#   slow*    holds a slot for 1 s and records how many slow hosts overlap
#   other    runs the command with FAKE_HOST set to the host name; exit status passes through
# Without -n it drains stdin first, as ssh(1) reads stdin (see "-n" in ssh(1)).
# Usage: fake-ssh.sh [-n] [-T] [-o OPT] ... [--] HOST COMMAND...
# Environment: FAKE_STATE names a directory for argv, call and overlap records.
noin=0
printf '%s\n' "$*" >>"$FAKE_STATE/argv.log"
while [ "$#" -gt 0 ]; do
  case $1 in
    -n)
      noin=1
      shift
      ;;
    -T) shift ;;
    -o | -l | -p | -i) shift 2 ;;
    --)
      shift
      break
      ;;
    -*)
      echo "fake-ssh: unknown option $1" >&2
      exit 64
      ;;
    *) break ;;
  esac
done
host=$1
shift
cmd=$*
printf '%s|%s\n' "$host" "$cmd" >>"$FAKE_STATE/calls.log"
if [ "$noin" -eq 0 ]; then
  cat >/dev/null
fi
case $host in
  down*)
    echo "ssh: connect to host $host port 22: Connection refused" >&2
    exit 255
    ;;
  denied*)
    echo "$host: Permission denied (publickey)." >&2
    exit 255
    ;;
  hang*)
    echo "$$" >"$FAKE_STATE/hang.pid"
    exec /bin/sleep 30
    ;;
  slow*)
    : >"$FAKE_STATE/run.$$"
    set -- "$FAKE_STATE"/run.*
    echo "$#" >>"$FAKE_STATE/overlap.log"
    /bin/sleep 1
    rm -f "$FAKE_STATE/run.$$"
    ;;
  *) ;;
esac
FAKE_HOST=$host sh -c "$cmd"
