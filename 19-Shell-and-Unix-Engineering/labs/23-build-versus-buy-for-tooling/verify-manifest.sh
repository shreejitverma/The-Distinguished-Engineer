#!/bin/sh
# verify-manifest.sh: fail-closed check that vendored tool files still match a manifest of pinned SHA-256 digests.
# Usage: verify-manifest.sh MANIFEST DIR
# Manifest line: NAME VERSION SHA256, the digest being 64 lowercase hex digits; blank lines and # lines are skipped.
# NAME is a file in DIR and must not contain a slash.
# Exit: 0 every entry matches, 1 drift or a missing file, 2 bad usage or bad manifest (including an empty one), 69 no SHA-256 tool.
unset IFS
if [ "$#" -ne 2 ]; then
  echo "usage: verify-manifest.sh MANIFEST DIR" >&2
  exit 2
fi
manifest=$1
dir=$2
if [ ! -r "$manifest" ] || [ ! -d "$dir" ]; then
  echo "verify-manifest: cannot read manifest or directory" >&2
  exit 2
fi
if command -v sha256sum >/dev/null 2>&1; then
  hasher=sha256sum
elif command -v shasum >/dev/null 2>&1; then
  hasher=shasum
else
  echo "verify-manifest: neither sha256sum nor shasum is installed" >&2
  exit 69
fi
# sha256_of FILE: print the digest; reading stdin keeps the file name out of the tool's output.
sha256_of() {
  if [ "$hasher" = sha256sum ]; then
    sum=$(sha256sum <"$1") || return 1
  else
    sum=$(shasum -a 256 <"$1") || return 1
  fi
  printf '%s\n' "${sum%% *}"
}
n=0
bad=0
drift=0
lineno=0
# The second condition keeps an unterminated last line: read fails at EOF but has already assigned the fields.
while read -r name version digest extra || [ -n "$name" ]; do
  lineno=$((lineno + 1))
  case $name in
    '' | '#'*) continue ;;
    *) ;;
  esac
  case $name in
    */* | . | ..)
      echo "verify-manifest: line $lineno: bad name" >&2
      bad=1
      continue
      ;;
    *) ;;
  esac
  case $digest in
    '' | *[!0123456789abcdef]*)
      echo "verify-manifest: line $lineno: bad digest" >&2
      bad=1
      continue
      ;;
    *) ;;
  esac
  if [ "${#digest}" -ne 64 ] || [ -n "$extra" ] || [ -z "$version" ]; then
    echo "verify-manifest: line $lineno: bad entry" >&2
    bad=1
    continue
  fi
  n=$((n + 1))
  file=$dir/$name
  if [ ! -f "$file" ]; then
    printf 'MISSING %s %s\n' "$name" "$version"
    drift=1
    continue
  fi
  actual=$(sha256_of "$file") || actual=unreadable
  if [ "$actual" = "$digest" ]; then
    printf 'ok %s %s\n' "$name" "$version"
  else
    printf 'DRIFT %s %s expected=%s actual=%s\n' "$name" "$version" "$digest" "$actual"
    drift=1
  fi
done <"$manifest"
if [ "$bad" -ne 0 ]; then
  exit 2
fi
if [ "$n" -eq 0 ]; then
  echo "verify-manifest: manifest has no entries" >&2
  exit 2
fi
if [ "$drift" -ne 0 ]; then
  exit 1
fi
exit 0
