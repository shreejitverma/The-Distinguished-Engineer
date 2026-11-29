#!/bin/sh
# comp_cmd.sh: a `complete -C` command.
# bash runs it with the command name, the word being completed and the previous word as $1, $2
# and $3, exports COMP_LINE, COMP_POINT and COMP_TYPE, and reads one candidate per output line.
# bash does not filter those candidates against the word, so the command filters by prefix itself.
# COMP_WORDS is an array and cannot be exported, so it reports as unset here.
# It logs what it saw to $PROBE_LOG.
printf 'cmd args=<%s><%s><%s> line=<%s> point=%s words=%s type=%s\n' \
  "$1" "$2" "$3" "${COMP_LINE-unset}" "${COMP_POINT-unset}" "${COMP_WORDS-unset}" "${COMP_TYPE-unset}" \
  >>"$PROBE_LOG"
for candidate in cmdalpha cmdbeta; do
  case $candidate in
    "$2"*) printf '%s\n' "$candidate" ;;
    *) ;;
  esac
done
