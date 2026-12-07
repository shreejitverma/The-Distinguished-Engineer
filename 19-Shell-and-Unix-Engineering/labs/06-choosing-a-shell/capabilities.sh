#!/bin/sh
# shellcheck disable=SC2016 # probe code is evaluated by the shell under test, so it is single-quoted on purpose
# Print one NAME=yes|no line per shell feature, plus a meta line, for the shell running this script.
# Every probe runs its code with eval in a subshell with output discarded, so a syntax error in one
# probe (dash and mksh parse a whole file before running it) cannot abort the others.
# Usage: sh capabilities.sh

probe() {
  if (eval "$2") >/dev/null 2>&1; then
    printf '%s=yes\n' "$1"
  else
    printf '%s=no\n' "$1"
  fi
}

# meta: bash is the one family whose answers depend on its major version and on POSIX mode.
bash_major=-
posix=-
if [ -n "${BASH_VERSION-}" ]; then
  bash_major=${BASH_VERSION%%.*}
  if (eval '[ -o posix ]') 2>/dev/null; then posix=yes; else posix=no; fi
fi
printf 'meta bash_major=%s posix=%s\n' "$bash_major" "$posix"

# POSIX.1-2024 core that every shell must have.
probe posix_core 'x=a.b.c; [ "$(echo "${x##*.}")" = c ] && [ "$((2 + 3))" = 5 ] && f() { return 3; } && { f; [ "$?" = 3 ]; } && case x in x) true ;; *) false ;; esac'
# Not in POSIX.1-2024, but mandated by Debian Policy 10.4 for /bin/sh.
probe local 'f() { local v=in; [ "$v" = in ]; }; v=out; f && [ "$v" = out ]'
# Specified by POSIX.1-2024 (XCU 2.9.2 Pipelines and the set option pipefail).
probe pipefail 'set -o pipefail; ! { false | true; }'
# Bash, ksh, zsh and others: not in POSIX.1-2024.
# PATH is emptied so a shell without [[ cannot pass by running a [[ program: Alpine's BusyBox installs
# /usr/bin/[[, which glob-matches, so dash would otherwise report yes there.
probe dbl_bracket 'PATH=/nonexistent; [[ abc == a* ]]'
probe indexed_array 'a=(x y); set -- "${a[@]}"; [ "$#" = 2 ] && [ "$2" = y ]'
probe assoc_array 'typeset -A m && m[k]=v && [ "${m[k]}" = v ]'
probe pattern_subst 'v=a-b-c; [ "${v//-/+}" = a+b+c ]'
probe dollar_squote 'v=$'\''a\tb'\''; [ "$v" = "$(printf "a\tb")" ]'
# yash <(cmd) is process redirection, not substitution: with two operands only the last survives.
probe process_subst '[ "$(cat <(echo a) <(echo b))" = "$(printf "a\nb")" ]'
