#!/bin/sh
# envfile-write: append NAME=VALUE to a GITHUB_ENV-style file so that a value can never add a
# second variable. A value without a newline uses the single-line form; any other value uses the
# NAME<<DELIMITER form with a delimiter that occurs nowhere in the value.
# Usage: envfile-write.sh FILE NAME VALUE
# Exit status: 0 on success, 2 on a usage error or an invalid NAME.

file=${1:?usage: envfile-write.sh FILE NAME VALUE}
name=${2:?usage: envfile-write.sh FILE NAME VALUE}
value=${3-}

case $name in
  [0-9]* | *[!A-Za-z0-9_]*)
    echo "envfile-write: invalid name: $name" >&2
    exit 2
    ;;
  *) ;;
esac

nl=$(printf '\nx')
nl=${nl%x}

case $value in
  *"$nl"*)
    n=1
    while :; do
      delim=GH_EOF_$n
      case $value in
        *"$delim"*) n=$((n + 1)) ;;
        *) break ;;
      esac
    done
    printf '%s<<%s\n%s\n%s\n' "$name" "$delim" "$value" "$delim" >>"$file"
    ;;
  *)
    printf '%s=%s\n' "$name" "$value" >>"$file"
    ;;
esac
