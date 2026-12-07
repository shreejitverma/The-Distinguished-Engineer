#!/bin/sh
# The worked example: a derivation's builder for the mini generic builder.
# Attributes arrive as environment variables, exactly as Nix passes them.
# DEMO_PRELUDE is shell text evaluated before the build, standing in for a builder script's functions.
set -eu
here=${0%/*}
out=${out:-$PWD/out}
# shellcheck source=SCRIPTDIR/minigeneric.sh
. "$here/minigeneric.sh"
eval "${DEMO_PRELUDE-}"
if [ "${DEMO_PRINT_PHASES-}" = 1 ]; then
  printPhases
  exit 0
fi
genericBuild
