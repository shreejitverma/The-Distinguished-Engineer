#!/bin/sh
# directive-hygiene.sh FILE...: enforce the house rules for ShellCheck directives, which ShellCheck itself does not.
#   1. every `# shellcheck disable=...` directive ends with a reason comment: `# shellcheck disable=SC2086 # why`
#   2. `disable=all` is never allowed
# Prints `FILE:LINE: problem: TEXT` for each violation and exits 1 when there is one; exit 2 on bad usage or an unreadable file.
set -eu

[ "$#" -ge 1 ] || {
  printf 'usage: directive-hygiene.sh FILE...\n' >&2
  exit 2
}

DIRECTIVE='^[[:space:]]*#[[:space:]]*shellcheck[[:space:]]+disable='
REASON='disable=[^ ]+[[:space:]]+#[[:space:]]*[^[:space:]#]'
ALL='disable=(all|[^ ]*,all)([ ,]|$)'

bad=0
for file in "$@"; do
  [ -r "$file" ] || {
    printf 'directive-hygiene.sh: cannot read %s\n' "$file" >&2
    exit 2
  }
  # grep exits 1 when it selects nothing, which is the clean case here
  hits=$(grep -n -E "$DIRECTIVE" "$file") || hits=
  [ -n "$hits" ] || continue
  while IFS= read -r hit; do
    num=${hit%%:*}
    text=${hit#*:}
    if printf '%s\n' "$text" | grep -E "$ALL" >/dev/null; then
      printf '%s:%s: disable-all: %s\n' "$file" "$num" "$text"
      bad=1
    elif ! printf '%s\n' "$text" | grep -E "$REASON" >/dev/null; then
      printf '%s:%s: no-reason: %s\n' "$file" "$num" "$text"
      bad=1
    fi
  done <<EOT
$hits
EOT
done
[ "$bad" -eq 0 ]
