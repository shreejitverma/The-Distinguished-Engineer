#!/bin/sh
# env-file.sh: load a brew.env file the way bin/brew does, then report chosen variables.
#
# Usage: env-file.sh FILE NAME...
# Prints NAME=<value> for each NAME that is set after loading FILE, or "NAME unset".
# The loader is export_homebrew_env_file from bin/brew (bash) translated to POSIX sh: the regexp
# ^(HOMEBREW_|SUDO_ASKPASS=|(all|no|ftp|https?)_proxy=) becomes a case, and the guard against
# overriding the variables bin/brew itself sets becomes a second case.
# This script presets HOMEBREW_PREFIX the way bin/brew does, so a file line cannot replace it.
set -u

file=${1-}
[ "$#" -ge 2 ] && [ -f "$file" ] || {
  echo "usage: env-file.sh FILE NAME..." >&2
  exit 2
}
shift

HOMEBREW_PREFIX=/real/prefix
export HOMEBREW_PREFIX

while read -r line; do
  case $line in
    HOMEBREW_* | SUDO_ASKPASS=* | all_proxy=* | no_proxy=* | ftp_proxy=* | http_proxy=* | https_proxy=*) ;;
    *) continue ;;
  esac
  case $line in
    HOMEBREW_BREW_FILE | HOMEBREW_BREW_FILE=* | HOMEBREW_PREFIX | HOMEBREW_PREFIX=* | \
      HOMEBREW_REPOSITORY | HOMEBREW_REPOSITORY=* | HOMEBREW_LIBRARY | HOMEBREW_LIBRARY=* | \
      HOMEBREW_USER_CONFIG_HOME | HOMEBREW_USER_CONFIG_HOME=*)
      continue
      ;;
    HOMEBREW_EXPERIMENTAL_RUST_FRONTEND=*)
      echo "Warning: Ignoring HOMEBREW_EXPERIMENTAL_RUST_FRONTEND. This cannot be set in an env file." >&2
      continue
      ;;
    *) ;;
  esac
  export "${line?}"
done <"$file"

for name in "$@"; do
  case $name in
    *[!A-Za-z0-9_]* | [0-9]* | "")
      echo "env-file.sh: bad name: $name" >&2
      exit 2
      ;;
    *) ;;
  esac
  eval "if [ \"\${$name+set}\" = set ]; then printf '%s=<%s>\\n' \"$name\" \"\${$name}\"; else echo \"$name unset\"; fi"
done
