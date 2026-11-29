#!/bin/sh
# app.sh: stand-in for the service an entrypoint hands over to; prints what it received.
printf 'app: %d args:' "$#"
if [ "$#" -gt 0 ]; then
  printf ' <%s>' "$@"
fi
printf '\n'
printf 'pid: %s\n' "$$"
printf 'user: %s\n' "${APP_USER-unset}"
printf 'password-length: %s\n' "${#APP_PASSWORD}"
printf 'password-file-var: %s\n' "${APP_PASSWORD_FILE-unset}"
printf 'init-exec: %s\n' "${FROM_EXEC-unset}"
printf 'init-source: %s\n' "${FROM_SOURCE-unset}"
