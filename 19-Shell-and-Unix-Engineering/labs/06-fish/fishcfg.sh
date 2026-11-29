#!/bin/sh
# fishcfg: run fish with its configuration files enabled (conf.d, config.fish, universal variables).
# Usage: fishcfg.sh -c CODE [ARG...]
# The caller points HOME, XDG_CONFIG_HOME and XDG_DATA_HOME at a scratch directory first.
exec "${LAB_FISH:-fish}" "$@"
