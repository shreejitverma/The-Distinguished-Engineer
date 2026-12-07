#!/bin/sh
# kexpand: port of the kubelet's $(VAR) expansion for container commands and probe commands.
# Source: third_party/forked/golang/expansion/expand.go (Expand, tryReadVariableName, MappingFuncFor),
# read on 2026-11-29. The container's static env is given as KX_NAME=value environment variables.
# Usage: KX_NAME=value ... kexpand.sh ARG...   prints each expanded argument as <arg>.
# AWK may name another awk plus one argument, for example "busybox awk". read splits it into words
# in every shell; an unquoted ${AWK} would not, because native zsh does not field-split expansions.
IFS=' ' read -r awk_cmd awk_arg <<EOF
${AWK:-awk}
EOF
# shellcheck disable=SC2016 # the awk scanner matches literal dollar signs
exec "$awk_cmd" ${awk_arg:+"$awk_arg"} '
function expand(input,    len, cursor, checkpoint, out, rest, r, j, name, advance) {
  len = length(input)
  checkpoint = 1
  out = ""
  for (cursor = 1; cursor <= len; cursor++) {
    if (substr(input, cursor, 1) == "$" && cursor < len) {
      out = out substr(input, checkpoint, cursor - checkpoint)
      rest = substr(input, cursor + 1)
      r = substr(rest, 1, 1)
      if (r == "$") {
        out = out "$"
        advance = 1
      } else if (r == "(") {
        j = index(substr(rest, 2), ")")
        if (j > 0) {
          name = substr(rest, 2, j - 1)
          if (("KX_" name) in ENVIRON) {
            out = out ENVIRON["KX_" name]
          } else {
            out = out "$(" name ")"
          }
          advance = j + 1
        } else {
          out = out "$("
          advance = 1
        }
      } else {
        out = out "$" r
        advance = 1
      }
      cursor += advance
      checkpoint = cursor + 1
    }
  }
  return out substr(input, checkpoint)
}
BEGIN {
  for (i = 1; i < ARGC; i++) {
    printf "<%s>\n", expand(ARGV[i])
  }
  exit
}
' "$@"
