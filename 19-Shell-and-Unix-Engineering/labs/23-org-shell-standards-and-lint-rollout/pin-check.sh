#!/bin/sh
# pin-check.sh PINFILE [COMMAND]: fail unless the linter COMMAND (default: shellcheck) reports the pinned version.
# PINFILE holds a line `shellcheck=VERSION` (blank lines and `#` comments allowed).
# Exit 0 when the versions are equal, 1 on a mismatch, 2 when the pin or the tool cannot be read.
set -eu

[ "$#" -ge 1 ] && [ "$#" -le 2 ] || {
  printf 'usage: pin-check.sh PINFILE [COMMAND]\n' >&2
  exit 2
}
pinfile=$1
tool=${2:-shellcheck}

[ -r "$pinfile" ] || {
  printf 'pin-check.sh: cannot read %s\n' "$pinfile" >&2
  exit 2
}
want=
while IFS= read -r line || [ -n "$line" ]; do
  case $line in
    shellcheck=*) want=${line#shellcheck=} ;;
    *) ;;
  esac
done <"$pinfile"
[ -n "$want" ] || {
  printf 'pin-check.sh: no shellcheck= line in %s\n' "$pinfile" >&2
  exit 2
}

rc=0
report=$("$tool" --version 2>&1) || rc=$?
[ "$rc" -eq 0 ] || {
  printf 'pin-check.sh: %s --version failed with status %s\n' "$tool" "$rc" >&2
  exit 2
}
have=$(printf '%s\n' "$report" | awk '$1 == "version:" { print $2; exit }')
[ -n "$have" ] || {
  printf 'pin-check.sh: no "version:" line in the output of %s --version\n' "$tool" >&2
  exit 2
}

if [ "$have" = "$want" ]; then
  printf 'pin ok: shellcheck %s\n' "$have"
else
  printf 'pin mismatch: pinned %s, found %s\n' "$want" "$have"
  exit 1
fi
