#!/bin/sh
# per: a model of cloud-init-per (cloud-init 26.2 tools/cloud-init-per).
# Runs CMD once, once per instance, or always, using one semaphore file per NAME.
# The semaphore is written AFTER the command and whatever its status, so a command
# that failed is still recorded as done.
# Usage: per.sh once|instance|always NAME CMD [ARG...]
# The real script uses /var/lib/cloud/sem and /var/lib/cloud/instance/sem and must run as root;
# this model takes both directories from PER_ONCE_DIR and PER_INSTANCE_DIR.
set -u

if [ "$#" -lt 3 ]; then
  echo "usage: $0 once|instance|always NAME CMD [ARG...]" >&2
  exit 1
fi
freq=$1
name=$(printf '%s\n' "$2" | sed 's/-/_/g')
shift 2

case $name in
  */*)
    echo "name cannot contain a /" >&2
    exit 1
    ;;
  *) ;;
esac

case $freq in
  once | always) sem=${PER_ONCE_DIR:?}/bootper.$name.$freq ;;
  instance) sem=${PER_INSTANCE_DIR:?}/bootper.$name.$freq ;;
  *)
    echo "invalid frequency: $freq" >&2
    exit 1
    ;;
esac

mkdir -p "${sem%/*}" || exit 1
if [ "$freq" != always ] && [ -e "$sem" ]; then
  exit 0
fi
"$@"
ret=$?
now=$(date +%s) || exit 1
printf '%s\t%s\n' "$ret" "$now" >"$sem" || exit 1
exit "$ret"
