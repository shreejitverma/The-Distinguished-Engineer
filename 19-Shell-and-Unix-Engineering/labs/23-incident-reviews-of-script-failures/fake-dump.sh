#!/bin/sh
# Stand-in for a dump program such as pg_dump; FAKE_MODE selects how it behaves.
#   ok          write three rows and exit 0
#   fail-early  write nothing, complain on stderr, exit 1 (a version mismatch fails like this)
#   fail-late   write one row, complain on stderr, exit 1 (a dropped connection fails like this)
case ${FAKE_MODE:-ok} in
  ok)
    printf 'row-1\nrow-2\nrow-3\n'
    ;;
  fail-early)
    echo "fake-dump: server version mismatch" >&2
    exit 1
    ;;
  fail-late)
    printf 'row-1\n'
    echo "fake-dump: connection lost" >&2
    exit 1
    ;;
  *)
    echo "fake-dump: unknown FAKE_MODE" >&2
    exit 2
    ;;
esac
