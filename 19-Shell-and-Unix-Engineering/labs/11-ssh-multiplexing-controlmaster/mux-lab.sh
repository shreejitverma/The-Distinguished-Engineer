#!/bin/sh
# Start or stop a private sshd on 127.0.0.1 for the multiplexing lab.
#   mux-lab.sh up DIR [MAXSESSIONS]   create keys and config under DIR, start sshd, print its port
#   mux-lab.sh down DIR               stop every ssh and sshd process that uses DIR
# DIR must already exist and be owned by the caller; nothing outside DIR is touched.
set -u

find_sshd() {
  ssh_bin=$(command -v ssh) || return 1
  for cand in "${SSHD:-}" "${ssh_bin%/*}/../sbin/sshd" "$(command -v sshd 2>/dev/null)" \
    /usr/sbin/sshd /usr/local/sbin/sshd /opt/homebrew/sbin/sshd; do
    if [ -n "$cand" ] && [ -x "$cand" ]; then
      # sshd re-executes itself and needs an absolute path.
      (cd "${cand%/*}" && printf '%s/%s\n' "$PWD" "${cand##*/}")
      return 0
    fi
  done
  return 1
}

up() {
  dir=$1
  maxsessions=${2:-10}
  sshd=$(find_sshd) || {
    echo "mux-lab: no sshd found (set SSHD)" >&2
    return 1
  }
  ssh-keygen -q -t ed25519 -N '' -f "$dir/hostkey" || return 1
  ssh-keygen -q -t ed25519 -N '' -f "$dir/userkey" || return 1
  cp "$dir/userkey.pub" "$dir/authorized_keys"
  chmod 600 "$dir/authorized_keys"
  cat >"$dir/sshd_config" <<CONF
ListenAddress 127.0.0.1
HostKey $dir/hostkey
AuthorizedKeysFile $dir/authorized_keys
PasswordAuthentication no
KbdInteractiveAuthentication no
UsePAM no
StrictModes no
MaxSessions $maxsessions
LogLevel INFO
CONF
  # A port is free if sshd stays up and reports that it is listening.
  base=$((22900 + $$ % 90))
  n=0
  while [ "$n" -lt 40 ]; do
    port=$((base + n))
    : >"$dir/sshd.log"
    # exec makes the background job sshd itself, so $! is its pid; yash would otherwise keep a forked
    # shell waiting for it with the caller's stdout still open, and `run` around "up" would never end.
    { exec "$sshd" -D -e -f "$dir/sshd_config" -p "$port"; } >"$dir/sshd.log" 2>&1 </dev/null &
    pid=$!
    t=0
    while [ "$t" -lt 50 ]; do
      if grep -q 'Server listening' "$dir/sshd.log" 2>/dev/null; then
        break 2
      fi
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.1
      t=$((t + 1))
    done
    kill "$pid" 2>/dev/null
    n=$((n + 1))
  done
  if [ "$n" -ge 40 ]; then
    echo "mux-lab: could not start sshd" >&2
    return 1
  fi
  echo "$pid" >"$dir/sshd.pid"
  echo "$port" >"$dir/port"
  hostpub=$(cut -d' ' -f1,2 "$dir/hostkey.pub") || return 1
  printf '[127.0.0.1]:%s %s\n' "$port" "$hostpub" >"$dir/known_hosts"
  cat >"$dir/ssh_config" <<CONF
Host mux
  HostName 127.0.0.1
  Port $port
  IdentityFile $dir/userkey
  IdentitiesOnly yes
  UserKnownHostsFile $dir/known_hosts
  StrictHostKeyChecking yes
  BatchMode yes
  LogLevel ERROR
  ControlPath $dir/cm
CONF
  echo "$port"
}

down() {
  dir=$1
  # Ask a persistent master to exit politely, then stop whatever still uses DIR.
  ssh -F "$dir/ssh_config" -O exit mux >/dev/null 2>&1
  pkill -f "$dir/ssh_config" 2>/dev/null
  if [ -f "$dir/sshd.pid" ]; then
    sshd_pid=$(cat "$dir/sshd.pid")
    kill "$sshd_pid" 2>/dev/null
  fi
  return 0
}

case ${1:-} in
  up) up "$2" "${3:-10}" ;;
  down) down "$2" ;;
  *)
    echo "usage: mux-lab.sh up DIR [MAXSESSIONS] | down DIR" >&2
    exit 2
    ;;
esac
