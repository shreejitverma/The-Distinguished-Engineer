#!/bin/sh
# resolve-locale: print the locale name POSIX.1-2024 XBD 8.2 selects for one category.
# Precedence: a non-empty LC_ALL, then a non-empty LC_xxx of that category, then a
# non-empty LANG; otherwise the implementation default, printed as the word "default".
# Usage: resolve-locale.sh CATEGORY      (for example LC_CTYPE)
# Example: LC_ALL= LC_CTYPE=C.UTF-8 LANG=C resolve-locale.sh LC_CTYPE  ->  C.UTF-8
if [ "$#" -ne 1 ]; then
  echo "usage: resolve-locale.sh CATEGORY" >&2
  exit 2
fi
case $1 in
  LC_COLLATE) own=${LC_COLLATE-} ;;
  LC_CTYPE) own=${LC_CTYPE-} ;;
  LC_MESSAGES) own=${LC_MESSAGES-} ;;
  LC_MONETARY) own=${LC_MONETARY-} ;;
  LC_NUMERIC) own=${LC_NUMERIC-} ;;
  LC_TIME) own=${LC_TIME-} ;;
  *)
    echo "resolve-locale: not a locale category: $1" >&2
    exit 2
    ;;
esac
if [ -n "${LC_ALL-}" ]; then
  printf '%s\n' "$LC_ALL"
elif [ -n "$own" ]; then
  printf '%s\n' "$own"
elif [ -n "${LANG-}" ]; then
  printf '%s\n' "$LANG"
else
  printf 'default\n'
fi
