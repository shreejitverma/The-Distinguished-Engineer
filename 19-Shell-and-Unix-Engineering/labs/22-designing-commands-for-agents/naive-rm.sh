#!/bin/sh
# naive-rm: the prompt-reading anti-pattern, kept as a counter-example. Do not copy it.
# Usage: naive-rm.sh FILE
# It prompts on stderr, reads one line, and treats an empty answer as the default "yes".
# End of file on stdin (a closed or /dev/null stdin) gives an empty answer, so it deletes.
printf 'delete %s? [Y/n] ' "$1" >&2
answer=
read -r answer
case ${answer:-y} in
  y | Y | yes)
    rm -f -- "$1"
    printf 'deleted %s\n' "$1"
    ;;
  *) printf 'kept %s\n' "$1" ;;
esac
