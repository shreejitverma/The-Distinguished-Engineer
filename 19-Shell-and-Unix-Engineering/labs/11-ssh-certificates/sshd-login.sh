#!/bin/sh
# sshd-login.sh DIR HOST CMD... - log in as the current user with a real ssh client against a real
# sshd that runs in inetd mode (sshd -i) as a ProxyCommand, so there is no listening port, no
# root, and no background process: sshd exits when the connection ends.
# sshd-login.sh --version prints MAJOR.MINOR of the sshd it would run, for example 10.0.
#
# Expects DIR/ca.pub (TrustedUserCAKeys), DIR/host (host key), DIR/user (client identity), and
# optionally DIR/user-cert.pub and DIR/known_hosts. Environment:
#   LAB_SSHD_EXTRA  extra sshd_config lines (newline separated), for example HostCertificate.
#   LAB_STRICT      StrictHostKeyChecking value for the client (default: no).
# Writes DIR/sshd_config, DIR/sshd.log (sshd -E, LogLevel VERBOSE) and DIR/ssh.err (client stderr);
# stdout is the remote command's stdout and the exit status is ssh's.
set -eu

sshd=$(command -v sshd 2>/dev/null) || sshd=
if [ -z "$sshd" ]; then
  for d in /usr/sbin /usr/local/sbin /opt/homebrew/sbin /usr/lib/ssh /usr/libexec; do
    if [ -x "$d/sshd" ]; then
      sshd=$d/sshd
      break
    fi
  done
fi
if [ -z "$sshd" ]; then
  echo "sshd-login: no sshd found" >&2
  exit 127
fi

if [ "${1-}" = --version ]; then
  # sshd -V prints "OpenSSH_10.0p2, OpenSSL ..."; a release without -V prints the same line in its usage text.
  banner=$("$sshd" -V 2>&1) || true
  printf '%s\n' "$banner" | sed -n 's/^OpenSSH_\([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p' | sed 1q
  exit 0
fi

if [ "$#" -lt 3 ]; then
  echo "usage: sshd-login.sh DIR HOST CMD..." >&2
  exit 2
fi
dir=$1
host=$2
shift 2

# sshd keeps the first value of a keyword, so the caller's extra lines go before the defaults.
{
  if [ -n "${LAB_SSHD_EXTRA:-}" ]; then
    printf '%s\n' "$LAB_SSHD_EXTRA"
  fi
  printf '%s\n' "HostKey $dir/host" "TrustedUserCAKeys $dir/ca.pub" "AuthorizedKeysFile none" \
    "PasswordAuthentication no" "KbdInteractiveAuthentication no" "UsePAM no" "StrictModes no" \
    "PidFile none" "LogLevel VERBOSE"
} >"$dir/sshd_config"
: >"$dir/sshd.log"

rc=0
ssh -F /dev/null -o BatchMode=yes -o IdentityAgent=none -o IdentitiesOnly=yes \
  -i "$dir/user" -o "CertificateFile=$dir/user-cert.pub" \
  -o "UserKnownHostsFile=$dir/known_hosts" -o GlobalKnownHostsFile=/dev/null \
  -o "StrictHostKeyChecking=${LAB_STRICT:-no}" -o ConnectTimeout=20 \
  -o "ProxyCommand=$sshd -i -f $dir/sshd_config -E $dir/sshd.log" \
  "$host" "$@" 2>"$dir/ssh.err" || rc=$?
exit "$rc"
