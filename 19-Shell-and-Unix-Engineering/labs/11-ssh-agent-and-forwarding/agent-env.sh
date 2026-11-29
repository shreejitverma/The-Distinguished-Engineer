#!/bin/sh
# agent-env.sh: find or start an ssh-agent from POSIX sh. Source it with `. ./agent-env.sh`.
#
# agent_probe  succeeds like `ssh-add -l`: status 0 when the agent holds keys, 1 when it holds none,
#              2 when it cannot be reached (ssh-add.c exits 2 for "unable to contact the agent").
# agent_spawn  prints Bourne-shell lines that set SSH_AUTH_SOCK and SSH_AGENT_PID, like `ssh-agent -s`.
# Override both before calling agent_ensure to test against another agent.

agent_probe() {
  ssh-add -l
}

agent_spawn() {
  ssh-agent -s
}

# agent_status: print unset, dead, empty, or live for the agent that $SSH_AUTH_SOCK names.
agent_status() {
  if [ -z "${SSH_AUTH_SOCK-}" ]; then
    echo unset
    return 0
  fi
  agent_probe >/dev/null 2>&1
  case $? in
    0) echo live ;;
    1) echo empty ;;
    *) echo dead ;;
  esac
}

# agent_ensure: keep a reachable agent, otherwise start one and import its environment.
agent_ensure() {
  case $(agent_status) in
    live | empty) return 0 ;;
    *) ;;
  esac
  agent_env=$(agent_spawn) || return 1
  eval "$agent_env" >/dev/null
  case $(agent_status) in
    live | empty) return 0 ;;
    *) ;;
  esac
  return 1
}

# agent_stop: ask the agent we started to exit and forget its environment.
agent_stop() {
  if [ -n "${SSH_AGENT_PID-}" ]; then
    kill "$SSH_AGENT_PID" 2>/dev/null
  fi
  unset SSH_AGENT_PID SSH_AUTH_SOCK
}
