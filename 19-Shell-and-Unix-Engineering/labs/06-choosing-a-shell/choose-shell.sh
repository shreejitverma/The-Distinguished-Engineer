#!/bin/sh
# Pick a shell by capability, not by name: print the first candidate that has every needed feature.
# Usage: sh choose-shell.sh need:FEATURE... CANDIDATE...
# FEATURE is a name printed by capabilities.sh; CANDIDATE is a shell command or path.
# Candidates that are not installed are skipped.
# Exit status: 0 and the resolved path on success, 1 and "none" when nothing qualifies,
# 2 on a usage error or an unknown feature.

here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd) || exit 2

have_need=no
have_cand=no
for arg in "$@"; do
  case $arg in
    need:?*) have_need=yes ;;
    need:*)
      echo "choose-shell: empty feature name" >&2
      exit 2
      ;;
    *) have_cand=yes ;;
  esac
done
if [ "$have_need" = no ] || [ "$have_cand" = no ]; then
  echo "usage: choose-shell.sh need:FEATURE... CANDIDATE..." >&2
  exit 2
fi

for cand in "$@"; do
  case $cand in
    need:*) continue ;;
    *) ;;
  esac
  # not "path": zsh ties path to PATH, so assigning it would replace the search path
  found=$(command -v "$cand") || continue
  case $found in /*) ;; *) continue ;; esac
  out=$("$found" "$here/capabilities.sh" 2>/dev/null) || continue
  ok=yes
  for arg in "$@"; do
    case $arg in
      need:*)
        name=${arg#need:}
        if ! printf '%s\n' "$out" | grep -q "^$name="; then
          echo "choose-shell: unknown feature: $name" >&2
          exit 2
        fi
        if ! printf '%s\n' "$out" | grep -qx "$name=yes"; then
          ok=no
          break
        fi
        ;;
      *) ;;
    esac
  done
  if [ "$ok" = yes ]; then
    printf '%s\n' "$found"
    exit 0
  fi
done
echo none
exit 1
