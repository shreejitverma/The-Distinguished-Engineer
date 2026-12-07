#!/bin/sh
# lineage: census of shell constructs by where they came from.
# Usage: lineage.sh GROUP
#   adopted   constructs from ksh88 that POSIX.2 (1992) put in the standard; every POSIX shell must pass
#   kept-out  KornShell constructs POSIX left unspecified (reserved words, reserved utility names, extensions)
# Prints one "name=ok" or "name=no" line per construct.
# Each construct is evaluated in its own subshell, so a syntax error costs only that one line.
# The subshell cannot affect the caller, and the code strings are single-quoted, so layout tools leave them alone.
# shellcheck disable=SC2016 # the code strings belong to the shell under test, not to this one

feature() {
  name=$1
  code=$2
  if (eval "$code") >/dev/null 2>&1 </dev/null; then
    printf '%s=ok\n' "$name"
  else
    printf '%s=no\n' "$name"
  fi
}

case ${1-} in
  adopted)
    feature command-substitution 'x=$(echo a); [ "$x" = a ]'
    feature arithmetic-expansion '[ $((2 * 3 + 1)) -eq 7 ]'
    feature suffix-removal 'x=file.tar.gz; [ "${x%.gz}" = file.tar ] && [ "${x%%.*}" = file ]'
    feature prefix-removal 'x=a/b/c; [ "${x#*/}" = b/c ] && [ "${x##*/}" = c ]'
    feature string-length 'x=abcd; [ "${#x}" -eq 4 ]'
    feature case-open-paren 'case a in (a) : ;; esac'
    feature function-definition 'f() { :; }; f'
    feature noclobber-override 'd=$(mktemp -d) || exit 1; trap "rm -rf \"$d\"" EXIT; : >"$d/f"; set -C; if echo x >"$d/f" 2>/dev/null; then exit 1; fi; echo y >|"$d/f"'
    ;;
  kept-out)
    # PATH points nowhere so that only the shell's own [[ counts: Alpine's BusyBox installs a
    # /usr/bin/[[ applet, which dash would otherwise run as an external test command.
    feature double-bracket 'PATH=/nonexistent; [[ a = a ]]'
    feature double-paren '((1 + 1 == 2))'
    feature function-keyword 'function f { :; }; f'
    feature typeset 'typeset x=1; [ "$x" = 1 ]'
    feature print 'print -r x'
    feature whence 'whence -v ls'
    feature here-string 'x=$(cat <<<"hi"); [ "$x" = hi ]'
    feature substring 'x=abcdef; [ "${x:1:2}" = bc ]'
    feature pattern-replace 'x=abc; [ "${x/b/X}" = aXc ]'
    feature array 'a=(1 2); [ "${#a[@]}" -eq 2 ]'
    feature select 'select i in a; do break; done </dev/null; [ "$?" -ne 127 ]'
    ;;
  *)
    echo "usage: lineage.sh adopted|kept-out" >&2
    exit 2
    ;;
esac
