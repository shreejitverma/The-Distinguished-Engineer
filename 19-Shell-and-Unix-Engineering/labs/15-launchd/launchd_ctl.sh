#!/bin/sh
# launchd_ctl.sh available | domain | up PLIST | kick LABEL | down LABEL | print LABEL | list LABEL | kill SIGNAL LABEL
# A bounded wrapper over launchctl(1) for the lab; every launchctl call is killed after 20 s.
#   available    exit 0 iff this host has launchctl and a user domain this account can bootstrap into
#   domain       print the domain target used: gui/UID when a GUI login exists, else user/UID
#   up PLIST     launchctl bootstrap DOMAIN PLIST (the exit status is launchctl's)
#   kick LABEL   launchctl kickstart -p DOMAIN/LABEL (runs the job now and prints its pid)
#   down LABEL   launchctl bootout DOMAIN/LABEL, then wait until the label no longer resolves
#   print LABEL  launchctl print DOMAIN/LABEL
#   list LABEL   the row of `launchctl list` for LABEL: PID, last exit status, label (tab separated)
#   kill SIG LABEL launchctl kill SIG DOMAIN/LABEL
set -u

uid=$(id -u)

# perl continues after a failed exec, so a missing launchctl must exit 127 rather than fall through to status 0.
lc() { perl -e 'alarm 20; exec { $ARGV[0] } @ARGV; print STDERR "$ARGV[0]: $!\n"; exit 127' launchctl "$@"; }

pick_domain() {
  if lc print "gui/$uid" >/dev/null 2>&1; then
    echo "gui/$uid"
  elif lc print "user/$uid" >/dev/null 2>&1; then
    echo "user/$uid"
  else
    return 1
  fi
}

usage() {
  echo 'usage: launchd_ctl.sh available | domain | up PLIST | kick LABEL | down LABEL | print LABEL | list LABEL | kill SIGNAL LABEL' >&2
  exit 2
}

cmd=${1:-}
case $cmd in
  available)
    os=$(uname -s)
    [ "$os" = Darwin ] && command -v launchctl >/dev/null 2>&1 && pick_domain >/dev/null
    ;;
  domain) pick_domain ;;
  up | kick | down | print | list)
    [ "$#" -eq 2 ] || usage
    domain=$(pick_domain) || exit 1
    case $cmd in
      up) lc bootstrap "$domain" "$2" ;;
      kick) lc kickstart -p "$domain/$2" ;;
      print) lc print "$domain/$2" ;;
      list) lc list | awk -F '\t' -v label="$2" '$3 == label { print }' ;;
      down)
        lc bootout "$domain/$2" 2>/dev/null
        # bootout can return before the job is fully gone; success means the label no longer resolves
        i=0
        while lc print "$domain/$2" >/dev/null 2>&1; do
          i=$((i + 1))
          [ "$i" -lt 100 ] || exit 1
          sleep 0.1
        done
        ;;
      *) usage ;;
    esac
    ;;
  kill)
    [ "$#" -eq 3 ] || usage
    domain=$(pick_domain) || exit 1
    lc kill "$2" "$domain/$3"
    ;;
  *) usage ;;
esac
