# shellcheck shell=sh
# gc-lib.sh: POSIX sh helpers for running gcloud from a non-interactive script.
# Source it with `.`; do not execute it.

# gc_init CONFIG_DIR: give this script its own property and credential store, and turn prompts off.
gc_init() {
  CLOUDSDK_CONFIG=$1
  CLOUDSDK_CORE_DISABLE_PROMPTS=1
  export CLOUDSDK_CONFIG CLOUDSDK_CORE_DISABLE_PROMPTS
}

# gc_prop_env SECTION/PROPERTY: print the environment variable that overrides the property,
# CLOUDSDK_ plus the upper-cased section, an underscore, and the upper-cased property name.
gc_prop_env() {
  gc_suffix=$(printf '%s' "$1" | tr 'a-z/' 'A-Z_')
  printf 'CLOUDSDK_%s\n' "$gc_suffix"
}

# gc_get_value PROPERTY: print the property on stdout; return 3 when it is unset or empty.
# gcloud prints "(unset)" on stderr and exits 0 for an unset property, so the exit status alone
# cannot tell set from unset: test the captured stdout, and keep stderr out of the capture.
gc_get_value() {
  gc_v=$(gcloud config get-value "$1" 2>/dev/null) || return
  [ -n "$gc_v" ] || return 3
  printf '%s\n' "$gc_v"
}

# gc_in_project PROJECT ARG...: run gcloud for PROJECT; an empty PROJECT adds no flag at all.
gc_in_project() {
  gc_p=$1
  shift
  if [ -n "$gc_p" ]; then
    gcloud --project="$gc_p" "$@"
  else
    gcloud "$@"
  fi
}

# gc_retry ATTEMPTS CMD [ARG...]: run CMD up to ATTEMPTS times, sleeping ${GC_RETRY_DELAY:-1}
# seconds between tries. Status 2 (gcloud's usage-error status) is returned at once: a retry of
# a malformed command can only fail again.
gc_retry() {
  gc_max=$1
  shift
  gc_try=1
  while :; do
    "$@" && return 0
    gc_rc=$?
    [ "$gc_rc" -ne 2 ] || return 2
    [ "$gc_try" -lt "$gc_max" ] || return "$gc_rc"
    gc_try=$((gc_try + 1))
    sleep "${GC_RETRY_DELAY:-1}"
  done
}
