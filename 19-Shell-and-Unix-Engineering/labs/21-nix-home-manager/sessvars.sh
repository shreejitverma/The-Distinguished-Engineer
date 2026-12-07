#!/bin/sh
# sessvars: write a file shaped like Home Manager's hm-session-vars.sh
# (modules/home-environment.nix home.sessionVariablesPackage; modules/lib/shell.nix export and
# prependToVar at nix-community/home-manager 5f5abf5e).
# Usage: sessvars.sh OUTFILE PATHDIRS [NAME=VALUE...]
# Values are written inside double quotes with no escaping, exactly as the original does.
set -eu
out=$1
dirs=$2
shift 2
{
  printf '%s\n' '# Only source this once.'
  # shellcheck disable=SC2016 # the text is written to a file for a later shell to expand
  printf '%s\n' 'if [ -n "${__HM_SESS_VARS_SOURCED-}" ]; then return; fi'
  printf '%s\n' 'export __HM_SESS_VARS_SOURCED=1'
  printf '\n'
  # "for kv;" walks the positional parameters; posh 0.14.1 rejects an empty "$@" under set -u.
  for kv; do
    printf 'export %s="%s"\n' "${kv%%=*}" "${kv#*=}"
  done
  # shellcheck disable=SC2016 # the format is written to a file for a later shell to expand
  printf 'export PATH="%s${PATH:+:}$PATH"\n' "$dirs"
} >"$out"
