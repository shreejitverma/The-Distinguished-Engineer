#!/bin/sh
# lint-pins.sh FILE... - report references that are not pinned to an immutable identifier.
#
# GitHub Actions workflow files (*.yml, *.yaml): every "uses:" must end in @ plus a full-length
# 40-digit lowercase commit SHA, or, for docker://, in @sha256: plus 64 digits; "./" local actions
# are skipped. Dockerfiles (Dockerfile, Dockerfile.*, *.Dockerfile): every FROM image must carry
# @sha256: plus 64 digits; scratch and earlier stage names are skipped.
#
# Limitation: a "uses:" line inside a block scalar (for example a run: | script) is read as a
# real reference.
# Exit status: 0 nothing unpinned, 1 at least one unpinned reference, 2 usage error.
set -u

[ "$#" -ge 1 ] || {
  echo 'usage: lint-pins.sh FILE...' >&2
  exit 2
}
for f in "$@"; do
  base=${f##*/}
  case $base in
    *.yml | *.yaml | Dockerfile | Dockerfile.* | *.Dockerfile) ;;
    *)
      printf 'lint-pins: %s: not a workflow or Dockerfile\n' "$f" >&2
      exit 2
      ;;
  esac
done

awk '
  function digest_pinned(ref,   i, hex) {
    i = index(ref, "@sha256:")
    if (i == 0) return 0
    hex = substr(ref, i + 8)
    return (length(hex) == 64 && hex ~ /^[0-9a-f]+$/)
  }
  function report(ref) {
    printf "%s:%d: unpinned: %s\n", FILENAME, FNR, ref
    unpinned++
  }
  FNR == 1 {
    base = FILENAME
    sub(/.*\//, "", base)
    kind = (base ~ /\.ya?ml$/) ? "actions" : "docker"
    split("", aliases)
  }
  kind == "actions" && /^[ \t-]*uses:[ \t]*/ {
    ref = $0
    sub(/^[ \t-]*uses:[ \t]*/, "", ref)
    sub(/[ \t]+#.*$/, "", ref)
    sub(/[ \t]+$/, "", ref)
    sub(/^[\042\047]/, "", ref)
    sub(/[\042\047]$/, "", ref)
    if (ref ~ /^\.\//) next
    checked++
    if (ref ~ /^docker:\/\//) {
      ok = digest_pinned(ref)
    } else {
      at = 0
      for (i = length(ref); i > 0; i--) {
        if (substr(ref, i, 1) == "@") { at = i; break }
      }
      sha = (at > 0) ? substr(ref, at + 1) : ""
      ok = (length(sha) == 40 && sha ~ /^[0-9a-f]+$/)
    }
    if (!ok) report(ref)
  }
  kind == "docker" && toupper($1) == "FROM" {
    k = 2
    while (k <= NF && substr($k, 1, 2) == "--") k++
    image = $k
    alias = ""
    if (toupper($(k + 1)) == "AS") alias = tolower($(k + 2))
    if (image == "scratch" || (tolower(image) in aliases)) {
      if (alias != "") aliases[alias] = 1
      next
    }
    checked++
    if (!digest_pinned(image)) report(image)
    if (alias != "") aliases[alias] = 1
  }
  END {
    printf "checked %d, unpinned %d\n", checked, unpinned
    exit (unpinned > 0)
  }
' "$@"
