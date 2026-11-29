#!/bin/sh
# Re-implementation of the text that nixpkgs pkgs.writeShellApplication generates.
# Mirrors pkgs/build-support/trivial-builders/default.nix (nixpkgs master, fetched 2026-11-28).
# Usage: wsa-gen.sh -f OUT [-s SHELL] [-o OPTION]... [-N] [-e NAME=VALUE]... [-p BINPATH] [-n] TEXT_FILE
#   -f OUT    write the generated script to OUT (the lab never relies on stdout)
#   -s SHELL  interpreter path for the shebang (runtimeShell); default /bin/bash
#   -o OPT    one `set -o OPT` line (bashOptions); default errexit, nounset, pipefail
#   -N        bashOptions = [ ]: no option lines at all
#   -e N=V    one runtimeEnv entry, quoted like lib.strings.escapeShellArg (string values only)
#   -p PATH   the already-joined lib.makeBinPath of runtimeInputs
#   -n        inheritPath = false: do not append $PATH
# Exit status 64 on a usage error, as in sysexits.h EX_USAGE.
LC_ALL=C
export LC_ALL

NL='
'

usage() {
  printf '%s\n' 'usage: wsa-gen.sh -f OUT [-s SHELL] [-o OPT]... [-N] [-e NAME=VALUE]... [-p BINPATH] [-n] TEXT_FILE' >&2
  exit 64
}

# quote VALUE: print VALUE the way lib.strings.escapeShellArg does.
# A non-empty value made only of [A-Za-z0-9,._+:@%/-] stays bare; anything else, including the
# empty string, is wrapped in single quotes with each embedded ' written as '\''.
quote() {
  case $1 in
    '') printf "''" ;;
    *[!A-Za-z0-9,._+:@%/-]*)
      rest=$1
      out=
      while :; do
        case $rest in
          *\'*)
            out=$out${rest%%\'*}"'\\''"
            rest=${rest#*\'}
            ;;
          *)
            out=$out$rest
            break
            ;;
        esac
      done
      printf "'%s'" "$out"
      ;;
    *) printf '%s' "$1" ;;
  esac
}

dest=
shell=/bin/bash
opts=
no_opts=
envs=
binpath=
no_inherit=
while getopts f:s:o:Ne:p:n flag; do
  case $flag in
    f) dest=$OPTARG ;;
    s) shell=$OPTARG ;;
    o) opts=$opts$OPTARG$NL ;;
    N) no_opts=1 ;;
    e) envs=$envs$OPTARG$NL ;;
    p) binpath=$OPTARG ;;
    n) no_inherit=1 ;;
    *) usage ;;
  esac
done
shift $((OPTIND - 1))
[ "$#" -eq 1 ] && [ -n "$dest" ] || usage
text_file=$1

if [ -z "$opts" ]; then
  opts=errexit${NL}nounset${NL}pipefail$NL
fi

# lib.toShellVar refuses names that are not valid POSIX shell names; do the same before writing.
while IFS= read -r entry; do
  [ -n "$entry" ] || continue
  name=${entry%%=*}
  case $name in
    '' | [0-9]* | *[!A-Za-z0-9_]*)
      printf 'wsa-gen.sh: %s is not a valid shell variable name\n' "$name" >&2
      exit 64
      ;;
    *) ;;
  esac
done <<EOF_ENVS
$envs
EOF_ENVS

path_value=$binpath
if [ -z "$no_inherit" ]; then
  if [ -n "$path_value" ]; then
    path_value=$path_value:\$PATH
  else
    path_value=\$PATH
  fi
fi

{
  printf '#!%s\n' "$shell"
  if [ -n "$no_opts" ]; then
    printf '\n'
  else
    while IFS= read -r opt; do
      [ -n "$opt" ] || continue
      printf 'set -o %s\n' "$opt"
    done <<EOF_OPTS
$opts
EOF_OPTS
  fi
  while IFS= read -r entry; do
    [ -n "$entry" ] || continue
    name=${entry%%=*}
    value=${entry#*=}
    quoted=$(quote "$value")
    printf '%s=%s\nexport %s\n' "$name" "$quoted" "$name"
  done <<EOF_ENVS
$envs
EOF_ENVS
  printf '\nexport PATH="%s"\n' "$path_value"
  printf '\n'
  cat <"$text_file"
  printf '\n'
} >"$dest"
