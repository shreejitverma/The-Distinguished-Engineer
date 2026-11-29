#!/bin/sh
# capture-real-openssh.sh WORKDIR: run the real ssh-agent, ssh-add and ssh-keygen once and print a transcript.
# Not part of the bats suite: the matrix images carry no OpenSSH client, so this is how the note's
# "real OpenSSH" output was captured. WORKDIR must be an empty directory; it holds throwaway keys and
# one agent socket (relative name, so a long WORKDIR cannot exceed sun_path). Nothing outside it is touched.

work=${1:?usage: capture-real-openssh.sh WORKDIR}
cd "$work" || exit 1
listing=$(ls -A .)
[ -z "$listing" ] || {
  echo "capture-real-openssh.sh: $work is not empty" >&2
  exit 1
}

unset SSH_AUTH_SOCK SSH_AGENT_PID
echo '$ ssh -V'
ssh -V 2>&1

echo '$ ssh-add -l   # SSH_AUTH_SOCK unset'
ssh-add -l
echo "exit=$?"

echo '$ ssh-agent -s -a agent.sock'
out=$(ssh-agent -s -a agent.sock)
printf '%s\n' "$out"
eval "$out" >/dev/null

echo '$ ls -l agent.sock'
# shellcheck disable=SC2012 # the mode column of ls is what is shown
ls -l agent.sock | awk '{ print $1, $NF }'

echo '$ ssh-add -l   # empty agent'
ssh-add -l
echo "exit=$?"

ssh-keygen -q -t ed25519 -N '' -C 'lab-key-EXAMPLE-NOT-A-REAL-KEY' -f k1
echo '$ ssh-add -t 600 k1'
ssh-add -t 600 k1 2>&1
echo "exit=$?"
echo '$ ssh-add -l'
ssh-add -l >list.txt
echo "exit=$?"
awk '{ print $1, $3, $4 }' list.txt

echo '$ ssh-add -Q   # agent protocol extensions'
ssh-add -Q 2>&1

echo '$ kill -USR1 AGENT_PID; ssh-add -l'
kill -USR1 "$SSH_AGENT_PID"
sleep 1
ssh-add -l
echo "exit=$?"

echo '$ ssh -F /dev/null -G example.invalid | grep -i -e forwardagent -e identityagent -e addkeystoagent'
ssh -F /dev/null -G example.invalid | grep -i -e '^forwardagent' -e '^identityagent' -e '^addkeystoagent'

echo '$ ssh-agent -k'
ssh-agent -k
sleep 1
echo '$ ssh-add -l   # after the agent was killed'
ssh-add -l 2>&1
echo "exit=$?"
