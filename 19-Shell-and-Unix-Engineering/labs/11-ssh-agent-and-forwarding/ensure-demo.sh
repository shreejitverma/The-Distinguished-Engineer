#!/bin/sh
# ensure-demo.sh MODE DIR: drive agent-env.sh against the toy agent in $AGENTLAB.
# MODE is status (classify five agent situations), ensure (reuse or start an agent), or
# quoting (what `eval $(agent)` does to a socket path that contains two spaces).
# DIR holds the sockets and pid files; the caller creates it and removes it.

here=$(cd "$(dirname "$0")" && pwd -P)
# shellcheck source=SCRIPTDIR/agent-env.sh
. "$here/agent-env.sh"

mode=${1:?usage: ensure-demo.sh MODE DIR}
dir=${2:?usage: ensure-demo.sh MODE DIR}
lab=${AGENTLAB:?AGENTLAB must name the compiled agentlab}
AGENT_NAME=agent

agent_probe() {
  "$lab" client "$SSH_AUTH_SOCK" list
}

agent_spawn() {
  "$lab" agent -s -t 60 -p "$dir/$AGENT_NAME.pid" -a "$dir/$AGENT_NAME.sock"
}

# report NAME: print NAME=status for the agent $SSH_AUTH_SOCK names.
report() {
  state=$(agent_status)
  printf "%s=%s\n" "$1" "$state"
}

# start_agent: run agent_spawn and import its environment into this shell.
start_agent() {
  agent_out=$(agent_spawn) || return 1
  eval "$agent_out" >/dev/null
}

# wait_dead SOCKET: wait, bounded, until nothing answers on SOCKET any more.
wait_dead() {
  i=0
  while [ "$i" -lt 50 ]; do
    "$lab" client "$1" list >/dev/null 2>&1
    [ $? -eq 2 ] && return 0
    i=$((i + 1))
    sleep 0.1
  done
  return 1
}

case $mode in
  status)
    unset SSH_AUTH_SOCK
    report unset
    SSH_AUTH_SOCK=$dir/none.sock
    report missing
    AGENT_NAME=stale
    start_agent
    kill -KILL "$SSH_AGENT_PID"
    wait_dead "$SSH_AUTH_SOCK" || echo 'stale agent still answers'
    if [ -S "$SSH_AUTH_SOCK" ]; then
      echo 'stale-file=socket'
    fi
    report stale
    AGENT_NAME=fresh
    start_agent
    report fresh
    "$lab" client "$SSH_AUTH_SOCK" add alice >/dev/null
    report loaded
    agent_stop
    ;;
  ensure)
    AGENT_NAME=first
    unset SSH_AUTH_SOCK
    SSH_AUTH_SOCK=$dir/none.sock
    report before
    agent_ensure || exit 1
    report after
    exported=$(env | grep -c "^SSH_AUTH_SOCK=")
    printf "exported=%s\n" "$exported"
    first_pid=$SSH_AGENT_PID
    first_sock=$SSH_AUTH_SOCK
    AGENT_NAME=second
    agent_ensure || exit 1
    if [ "$SSH_AGENT_PID" = "$first_pid" ] && [ "$SSH_AUTH_SOCK" = "$first_sock" ]; then
      echo reused=yes
    else
      echo reused=no
    fi
    agent_stop
    wait_dead "$first_sock" && echo stopped=yes
    ;;
  quoting)
    AGENT_NAME=q
    out=$(agent_spawn)
    want=$dir/q.sock
    got=$(
      eval "$out" >/dev/null
      printf '%s\n' "$SSH_AUTH_SOCK"
    )
    if [ "$got" = "$want" ]; then echo quoted=intact; else echo quoted=changed; fi
    # shellcheck disable=SC2086,SC2248 # the unquoted expansion is what this mode demonstrates
    got=$(
      eval $out >/dev/null
      printf '%s\n' "$SSH_AUTH_SOCK"
    )
    if [ "$got" = "$want" ]; then echo unquoted=intact; else echo unquoted=changed; fi
    ;;
  *)
    echo "ensure-demo.sh: unknown mode $mode" >&2
    exit 2
    ;;
esac
