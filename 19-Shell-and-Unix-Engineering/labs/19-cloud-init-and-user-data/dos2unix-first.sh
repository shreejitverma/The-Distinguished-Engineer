#!/bin/sh
# dos2unix-first: a model of cloudinit.util.dos2unix(), which the script handlers apply to every
# script part before writing it (cloud-init 26.2 cloudinit/util.py).
# The conversion happens only if the FIRST line ends in CR LF; then every CR LF becomes LF.
# A file whose first line ends in LF is returned untouched even if later lines end in CR LF.
# Simplification: awk adds a final newline and also strips a CR on an unterminated last line.
# Usage: dos2unix-first.sh FILE   (set AWK to choose the awk implementation)
set -eu

if [ "$#" -ne 1 ]; then
  echo "usage: $0 FILE" >&2
  exit 2
fi
awk=${AWK:-awk}
file=$1
# Native zsh does not split an unquoted expansion, so "busybox awk" would be one command name.
if [ -n "${ZSH_VERSION-}" ]; then
  setopt SH_WORD_SPLIT
fi
# The word splitting is intended: AWK may be "busybox awk".
# shellcheck disable=SC2086,SC2248 # AWK is a command plus optional words
# shellcheck disable=SC2016 # the dollar signs are awk syntax
$awk 'NR == 1 { conv = ($0 ~ /\r$/) } { if (conv) sub(/\r$/, ""); print }' "$file"
