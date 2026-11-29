#!/bin/sh
# entrypoint.sh: the canonical container entrypoint, in POSIX sh.
# Order: normalize argv, resolve VAR_FILE secrets, run first-start init once, then exec.
# Environment (all optional except ENTRY_DEFAULT_CMD):
#   ENTRY_DEFAULT_CMD  command run when argv is empty or starts with a dash
#   ENTRY_INIT_DIR     directory of *.sh init files, run once per ENTRY_STATE_DIR
#   ENTRY_STATE_DIR    where the "initialized" marker lives
#   APP_USER, APP_PASSWORD  settings that may also be given as APP_USER_FILE, APP_PASSWORD_FILE
set -eu

usage_error() {
  printf 'entrypoint: %s\n' "$*" >&2
  exit 64
}

# file_env VAR [DEFAULT]: VAR from the environment, from the file named by VAR_FILE, or DEFAULT.
file_env() {
  fe_var=$1
  fe_default=${2-}
  eval "fe_val=\${$fe_var-}"
  eval "fe_file=\${${fe_var}_FILE-}"
  if [ -n "$fe_val" ] && [ -n "$fe_file" ]; then
    usage_error "both $fe_var and ${fe_var}_FILE are set"
  fi
  if [ -n "$fe_file" ]; then
    [ -r "$fe_file" ] || usage_error "${fe_var}_FILE is not a readable file: $fe_file"
    fe_val=$(cat "$fe_file")
  elif [ -z "$fe_val" ]; then
    fe_val=$fe_default
  fi
  export "$fe_var=$fe_val"
  unset "${fe_var}_FILE"
}

# run_init: run each *.sh in ENTRY_INIT_DIR once; executable files run, the others are sourced.
run_init() {
  [ -n "${ENTRY_INIT_DIR-}" ] || return 0
  [ -n "${ENTRY_STATE_DIR-}" ] || usage_error "ENTRY_INIT_DIR needs ENTRY_STATE_DIR"
  [ ! -e "$ENTRY_STATE_DIR/initialized" ] || return 0
  for f in "$ENTRY_INIT_DIR"/*; do
    [ -f "$f" ] || continue
    case $f in
      *.sh)
        if [ -x "$f" ]; then
          "$f"
        else
          # shellcheck disable=SC1090 # the init file is chosen at run time
          . "$f"
        fi
        ;;
      *) printf 'entrypoint: ignoring %s\n' "$f" >&2 ;;
    esac
  done
  : >"$ENTRY_STATE_DIR/initialized"
}

[ -n "${ENTRY_DEFAULT_CMD-}" ] || usage_error "ENTRY_DEFAULT_CMD is not set"

# 1. An empty argv or a leading dash means "run the default command with these arguments".
if [ "$#" -eq 0 ]; then
  set -- "$ENTRY_DEFAULT_CMD"
elif [ "${1#-}" != "$1" ]; then
  set -- "$ENTRY_DEFAULT_CMD" "$@"
fi

# 2. Settings that may arrive as files (Docker and Kubernetes secrets).
file_env APP_USER app
file_env APP_PASSWORD

# 3. First-start initialization.
run_init

# 4. Replace this shell with the service, so it is the process that receives signals.
exec "$@"
