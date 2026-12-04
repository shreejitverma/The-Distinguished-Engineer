#!/bin/sh
# Ask the real ShellCheck what it says about one index row and print computed key=value lines.
# For the row's code the script writes the bad fixture and the fixed fixture (fixtures.sh) into a scratch
# directory, runs ShellCheck with no rc file, and counts the findings of that code.
# usage: scan.sh version
#        scan.sh row CODE         findings in the bad and the fixed fixture, and the bad one's severity
#        scan.sh default CODE     findings in the bad fixture with no optional check enabled
#        scan.sh as CODE SHELL    findings in the bad fixture when ShellCheck is told the dialect SHELL (-s)
#        scan.sh other CODE CODE2 findings of CODE2 in CODE's bad fixture (what another release reports instead)
# The row is looked up in index.tsv (code, family, optional check, severity).

set -u

tab=$(printf '\t')
here=$(cd "$(dirname "$0")" && pwd) || exit 1

usage() {
  printf 'usage: %s version|row CODE|default CODE|as CODE SHELL|other CODE CODE2\n' "$0" >&2
  exit 2
}

# hits JSON CODE: print how many findings of CODE the json1 output JSON holds.
hits() {
  printf '%s\n' "$1" | tr '}' '\n' | grep -c "\"code\":${2#SC},"
}

# level JSON CODE: print the severity level ShellCheck assigned to the first finding of CODE, or none.
level() {
  found=$(printf '%s\n' "$1" | tr '}' '\n' | sed -n "s/.*\"level\":\"\([a-z]*\)\",\"code\":${2#SC},.*/\1/p" | head -n 1)
  printf '%s\n' "${found:-none}"
}

# lookup CODE: set family and optional from the index row, or exit 1.
lookup() {
  family=
  optional=
  while IFS=$tab read -r c f o _; do
    if [ "$c" = "$1" ]; then
      family=$f
      optional=$o
    fi
  done <"$here/index.tsv"
  if [ -z "$family" ]; then
    printf 'no such row: %s\n' "$1" >&2
    exit 1
  fi
}

# check OPTIONAL SHELL FILE: print the json1 findings of FILE; "-" as OPTIONAL means no optional check and
# "-" as SHELL means no dialect flag. ShellCheck exits 1 when it has findings, so its status is not an error.
check() {
  if [ "$1" = - ]; then
    if [ "$2" = - ]; then
      shellcheck --norc -f json1 "$3" || :
    else
      shellcheck --norc -s "$2" -f json1 "$3" || :
    fi
  else
    if [ "$2" = - ]; then
      shellcheck --norc -o "$1" -f json1 "$3" || :
    else
      shellcheck --norc -o "$1" -s "$2" -f json1 "$3" || :
    fi
  fi
}

[ "$#" -ge 1 ] || usage
cmd=$1
case $cmd in
  version)
    # exec, so a missing ShellCheck shows as the shell's status 127
    exec shellcheck --version
    ;;
  row | default) [ "$#" -eq 2 ] || usage ;;
  as | other) [ "$#" -eq 3 ] || usage ;;
  *) usage ;;
esac

code=$2
lookup "$code"
dir=$(mktemp -d "${TMPDIR:-/tmp}/scan.XXXXXX") || exit 1
trap 'rm -rf "$dir"' EXIT
# An isolated HOME and no rc file, so a developer's ~/.shellcheckrc never changes a result.
export HOME="$dir"
unset SHELLCHECK_OPTS XDG_CONFIG_HOME
"$here/fixtures.sh" "$code" bad >"$dir/bad.sh" || exit 1
"$here/fixtures.sh" "$code" fix >"$dir/fix.sh" || exit 1

case $cmd in
  row)
    bad=$(check "$optional" - "$dir/bad.sh")
    fix=$(check "$optional" - "$dir/fix.sh")
    printf 'code=%s\n' "$code"
    printf 'family=%s\n' "$family"
    nbad=$(hits "$bad" "$code")
    nfix=$(hits "$fix" "$code")
    sev=$(level "$bad" "$code")
    printf 'bad=%s\n' "$nbad"
    printf 'fix=%s\n' "$nfix"
    printf 'severity=%s\n' "$sev"
    ;;
  default)
    bad=$(check - - "$dir/bad.sh")
    printf 'code=%s\n' "$code"
    nbad=$(hits "$bad" "$code")
    printf 'bad=%s\n' "$nbad"
    ;;
  as)
    bad=$(check "$optional" "$3" "$dir/bad.sh")
    printf 'code=%s\n' "$code"
    printf 'dialect=%s\n' "$3"
    nbad=$(hits "$bad" "$code")
    printf 'bad=%s\n' "$nbad"
    ;;
  other)
    bad=$(check "$optional" - "$dir/bad.sh")
    printf 'code=%s\n' "$3"
    nbad=$(hits "$bad" "$3")
    printf 'bad=%s\n' "$nbad"
    ;;
  *) usage ;;
esac
