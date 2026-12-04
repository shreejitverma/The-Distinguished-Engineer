#!/bin/sh
# battery.sh MODE: probe which constructs the running shell accepts.
#
# Each construct is a snippet that exits 0 when the feature works.
# It runs in a subshell through eval, so a syntax error only fails that one line.
# Output is one "name:yes" or "name:no" line per construct.
#
# Modes:
#   baseline    constructs POSIX.1-2024 requires (every shell must print only "yes")
#   ext         constructs that POSIX leaves out or does not require (arrays, [[, ...)
#   ext-strict  like ext, but yash first enters its POSIXly-correct mode
#               (set -o posixly-correct); every other shell behaves exactly as in ext
mode=${1-}
case $mode in
  baseline | ext) ;;
  ext-strict)
    if [ -n "${YASH_VERSION-}" ]; then
      # shellcheck disable=SC3040 # this probe enables the yash-only option after identifying yash
      set -o posixly-correct
    fi
    ;;
  *)
    echo "usage: battery.sh baseline|ext|ext-strict" >&2
    exit 2
    ;;
esac

baseline_table() {
  cat <<'TABLE'
arith @@ [ "$((1 + 2))" = 3 ]
trim @@ x=abc; [ "${x#a}" = bc ]
default @@ unset v; [ "${v:-d}" = d ]
case @@ case b in a|b) true ;; *) false ;; esac
function @@ f() { return 0; }; f
cmdsub @@ [ "$(echo a)" = a ]
getopts @@ getopts a o -a
trap @@ trap : EXIT
read @@ echo hi | { read -r l; [ "$l" = hi ]; }
test @@ [ -e / ] && [ -d / ] && [ 1 -eq 1 ]
printf @@ [ "$(printf '%s' x)" = x ]
command-v @@ command -v sh >/dev/null
unset-f @@ f() { :; }; unset -f f
TABLE
}

ext_table() {
  cat <<'TABLE'
arrays @@ a=(x y); [ "${a[*]}" = "x y" ]
dbracket @@ x=; [[ a = a && -z $x ]]
function-kw @@ function f { :; }; f
local @@ f() { local v=1; [ "$v" = 1 ]; }; f
substr @@ x=abc; [ "${x:1:1}" = b ]
replace @@ x=abc; [ "${x/b/X}" = aXc ]
random @@ [ -n "${RANDOM-}" ]
pow @@ [ "$((2 ** 3))" = 8 ]
incr @@ x=1; [ "$((x++))" = 1 ] && [ "$x" = 2 ]
herestring @@ read -r v <<< hi; [ "$v" = hi ]
procsub @@ [ "$(cat <(echo a) <(echo b) | tr '\n' ' ')" = "a b " ]
ansi-c @@ [ "$(printf %s $'a\tb')" = "$(printf 'a\tb')" ]
pipefail @@ ( set -o pipefail; ! { false | true; } )
TABLE
}

case $mode in
  baseline) table=$(baseline_table) ;;
  *) table=$(ext_table) ;;
esac

printf '%s\n' "$table" | while IFS= read -r line; do
  name=${line%% @@ *}
  code=${line#* @@ }
  if (eval "$code") >/dev/null 2>&1 </dev/null; then
    printf '%s:yes\n' "$name"
  else
    printf '%s:no\n' "$name"
  fi
done
