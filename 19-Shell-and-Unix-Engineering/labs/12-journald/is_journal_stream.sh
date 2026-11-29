#!/bin/sh
# Decide whether this script's stderr is still the journal stream systemd set up, the check the
# native protocol document prescribes: compare $JOURNAL_STREAM ("st_dev:st_ino") with fstat(2).
# usage: is_journal_stream.sh PROBE [ERRFILE]
#   prints yes or no; PROBE is journal_probe; ERRFILE, when given, replaces stderr first, which
#   models a service script that redirects its own stderr.
probe=$1
if [ -n "${2-}" ]; then
  exec 2>>"$2"
fi
if [ -z "${JOURNAL_STREAM-}" ]; then
  printf 'no\n'
  exit 0
fi
id=$("$probe" stream-id) || exit 2
if [ "$id" = "$JOURNAL_STREAM" ]; then
  printf 'yes\n'
else
  printf 'no\n'
fi
