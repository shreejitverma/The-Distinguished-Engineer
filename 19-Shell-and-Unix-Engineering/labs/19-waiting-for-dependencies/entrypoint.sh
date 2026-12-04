#!/bin/sh
# entrypoint.sh APP [ARG...] - wait for a dependency, then become the application.
# environment: SVC (the svc helper), DEP_PORT (loopback port), DEP_TIMEOUT (seconds, default 20)
if [ "$#" -eq 0 ]; then
  echo 'usage: entrypoint.sh APP [ARG...]' >&2
  exit 2
fi
WAIT_FOR_LIB=1
# shellcheck source=SCRIPTDIR/wait-for.sh
. "${0%/*}/wait-for.sh"
wait_for_main -t "${DEP_TIMEOUT:-20}" -i 1 -- "$SVC" probe app 127.0.0.1 "$DEP_PORT" 1000 || exit "$?"
exec "$@"
