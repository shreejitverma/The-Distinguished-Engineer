#!/bin/sh
# fishrun: run fish with its configuration files disabled, so the output depends only on fish itself.
# Usage: fishrun.sh -c CODE [ARG...]   or   fishrun.sh SCRIPT [ARG...]
# LAB_FISH names the fish binary (default: fish).
exec "${LAB_FISH:-fish}" --no-config "$@"
