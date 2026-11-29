# shellcheck shell=sh
# Sourced by the direnv lab scripts; run under any POSIX shell.
#
# lab_isolate ROOT points every directory direnv reads or writes (config, data, cache, HOME)
# below ROOT and forgets any direnv state inherited from the caller, so a lab neither reads
# the user's real allow list and direnvrc nor leaves anything behind.
lab_isolate() {
  HOME=$1/home
  XDG_CONFIG_HOME=$1/cfg
  XDG_DATA_HOME=$1/data
  XDG_CACHE_HOME=$1/cache
  export HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME
  unset DIRENV_DIR DIRENV_FILE DIRENV_DIFF DIRENV_WATCHES DIRENV_CONFIG DIRENV_BASH \
    DIRENV_DEBUG DIRENV_LOG_FORMAT DIRENV_WARN_TIMEOUT DIRENV_DUMP_FILE_PATH DIRENV_IN_ENVRC \
    PROMPT_COMMAND
  mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_CACHE_HOME"
}
