#!/bin/sh
# fake-nu.sh: a stand-in for `nu` that records how it was called.
# Prints one argv<...> line per argument and the PAYLOAD environment variable, so a test can see
# exactly which bytes a POSIX shell handed to Nushell and in which position.
for arg in "$@"; do
  printf 'argv<%s>\n' "$arg"
done
printf 'env<%s>\n' "${PAYLOAD-unset}"
