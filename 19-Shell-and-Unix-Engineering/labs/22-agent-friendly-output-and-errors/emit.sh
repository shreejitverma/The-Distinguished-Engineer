#!/bin/sh
# emit: print LINES numbered lines on stdout, one warning line on stderr, then exit with STATUS.
# A stand-in for a noisy build or test command whose verdict is its exit status.
# Usage: emit.sh LINES STATUS
# Example: emit.sh 3 0  ->  line 1, line 2, line 3, then "warn: emit finished" on stderr
lines=${1-}
status=${2-}
case $lines in
  '' | *[!0-9]*) lines=bad ;;
  *) ;;
esac
case $status in
  '' | *[!0-9]*) status=bad ;;
  *) ;;
esac
if [ "$lines" = bad ] || [ "$status" = bad ]; then
  printf 'emit: error: usage: emit.sh LINES STATUS\n' >&2
  exit 2
fi
awk -v n="$lines" 'BEGIN { for (i = 1; i <= n; i++) printf "line %d\n", i }'
printf 'warn: emit finished\n' >&2
exit "$status"
