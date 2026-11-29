#!/usr/bin/env bash
# data-probe.bash: how data reaches `compgen` decides whether it runs as code.
# Usage: data-probe.bash MODE DIR
# DIR is a scratch directory made by the caller; every mode works inside it.
#   interpolated    data placed inside the -W argument with double quotes is expanded by compgen
#   array           data passed as a quoted array reference is expanded once, not twice
#   command-output  data produced by a command substitution inside -W is not expanded again
#   split           COMPREPLY=($(compgen -f ...)) splits a file name at its space, a read loop does not
# A mode that is safe prints the candidates and `no marker`; an unsafe one prints `marker created`.
# Example: data-probe.bash interpolated "$PWD"  ->  marker created

# shellcheck disable=SC2016,SC2034 # the single-quoted $( ) and ${items[@]} are deliberate data for compgen
set -u
mode=$1
cd "$2" || exit 1

emit() {
  printf '%s\n' 'item one' '$(echo pwned >marker)'
}

case ${mode} in
  interpolated)
    data='x $(echo pwned >marker)'
    compgen -W "${data}" >/dev/null
    if [ -f marker ]; then echo 'marker created'; else echo 'no marker'; fi
    ;;
  array)
    items=('a b' '$(echo pwned >marker)')
    compgen -W '"${items[@]}"' -- ''
    if [ -f marker ]; then echo 'marker created'; else echo 'no marker'; fi
    ;;
  command-output)
    IFS=$'\n' compgen -W '$(emit)' -- ''
    if [ -f marker ]; then echo 'marker created'; else echo 'no marker'; fi
    ;;
  split)
    : >'my file'
    : >myother
    # shellcheck disable=SC2207 # the unquoted substitution is the bug this mode demonstrates
    COMPREPLY=($(compgen -f -- my))
    echo "unquoted ${#COMPREPLY[@]}"
    COMPREPLY=()
    list=$(compgen -f -- my)
    while IFS= read -r line; do
      COMPREPLY+=("${line}")
    done <<<"${list}"
    echo "loop ${#COMPREPLY[@]}"
    ;;
  *)
    echo "unknown mode ${mode}" >&2
    exit 2
    ;;
esac
