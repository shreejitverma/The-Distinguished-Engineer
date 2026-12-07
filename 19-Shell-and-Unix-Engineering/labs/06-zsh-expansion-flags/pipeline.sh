#!/bin/sh
# pipeline.sh: clean, deduplicate, sort, and quote structured records in-process.
# In zsh, parameter expansion flags perform this without forking external utilities.
# In POSIX shells, parameter expansion flags trigger a bad substitution error.
# Usage: pipeline.sh [INPUT_STRING]

default_data="alpha,10,needs quoting
BETA,5,plain
alpha,10,needs quoting
GAMMA,2,wild*card"

# shellcheck disable=SC2034 # raw_data is referenced inside the eval string below
raw_data="${1:-$default_data}"

if [ -n "${ZSH_VERSION-}" ]; then
  # Execute zsh in-process transformation pipeline
  # shellcheck disable=SC2016 # zsh expands these values inside eval
  eval '
    setopt localoptions noksharrays noshwordsplit
    lines=("${(@f)raw_data}")
    typeset -a processed=()
    for line in "${(@)lines}"; do
      fields=("${(@s:,:)line}")
      tag="${(U)fields[1]}"
      id="${(l:4::0:)fields[2]}"
      val="${(q-)fields[3]}"
      processed+=("${id}:${tag}:${val}")
    done
    unique_sorted=("${(@uon)processed}")
    result="${(F)unique_sorted}"
    printf "%s\n" "$result"
  '
else
  printf 'unsupported: %s requires zsh expansion flags\n' "${0##*/}" >&2
  exit 2
fi
