#!/bin/sh
if [ "$#" -ne 1 ]; then
  printf '%s\n' 'usage: uppercase-file FILE' >&2
  exit 64
fi

exec tr '[:lower:]' '[:upper:]' <"$1"
