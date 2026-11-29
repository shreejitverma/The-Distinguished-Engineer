#!/bin/sh
# probe.sh: report which non-POSIX shell features the shell that runs it supports.
# Usage: probe.sh [FEATURE]
#   no argument   print every feature as NAME=VALUE, one per line
#   FEATURE       print only that feature; exit status 2 for an unknown name
# Each feature is source code run as `( eval "$code" )` in its own subshell with stderr discarded.
# A syntax error, or a fatal error from a special built-in, ends only that subshell, so an
# unsupported feature reports `no`.
# VALUE is what the feature's own code printed, so every line is computed, never a constant.

want=${1-}
seen=0

# feature NAME: read the feature's code from stdin, run it, and print NAME=OUTPUT.
# Print NAME=no when the code printed nothing: it failed to parse or a command was missing.
feature() {
  code=$(cat)
  [ -z "$want" ] || [ "$want" = "$1" ] || return 0
  seen=1
  out=$( (eval "$code") 2>/dev/null)
  printf '%s=%s\n' "$1" "${out:-no}"
}

# POSIX mode: bash started as sh or with --posix changes several of the features below.
feature posix_mode <<'EOF'
[ -o posix ] && echo yes || echo no
EOF

# ANSI-C quoting: a tab has length 1 only when the shell decodes the escape.
feature ansi_c_quote <<'EOF'
x=$'\t'
[ "${#x}" = 1 ] && echo yes || echo no
EOF

# The `function` keyword: where it is unknown, `function f {` is a command named function.
feature function_keyword <<'EOF'
function f { echo yes; }
f
EOF

# `local`: scoped when the function returns 0 and the caller's value survives; absent when it fails.
feature local_builtin <<'EOF'
v=g
f() { local v=l; }
f
st=$?
if [ "$st" = 0 ] && [ "$v" = g ]; then echo scoped; else echo absent; fi
EOF

# Double-bracket test: plain string equality, so a shell that only has `[[` as a command still works.
feature double_bracket <<'EOF'
[[ abc = abc ]] && echo yes || echo no
EOF

# Indexed arrays: print the element count.
feature indexed_array <<'EOF'
a=(x y)
echo ${#a[@]}
EOF

# Associative arrays through `typeset -A`: print the stored value.
feature assoc_array <<'EOF'
typeset -A m && m[k]=v && echo "${m[k]}"
EOF

# Here-string: print what `cat` read.
feature here_string <<'EOF'
cat <<<hi
EOF

# pipefail: print the pipeline status, which is 1 only when the option exists and works.
feature pipefail_status <<'EOF'
set -o pipefail
false | true
echo $?
EOF

# Is pipefail listed by `set -o`? This lets a test check a version-dependent shell against itself.
feature pipefail_listed <<'EOF'
set -o | grep pipefail >/dev/null && echo yes || echo no
EOF

# Alias built-in: dash, bash, and most others have it, posh does not.
feature alias_builtin <<'EOF'
command -v alias >/dev/null 2>&1 && echo yes || echo no
EOF

# `read -d`: print the first colon-terminated record, which needs the 2024 option.
feature read_delimiter <<'EOF'
printf 'a:b\n' | { read -r -d : x && echo "$x"; }
EOF

# Exponentiation in arithmetic expansion.
feature arith_power <<'EOF'
echo $((2**3))
EOF

# Leading zeros in arithmetic: 9 means octal 010, 11 means decimal 10.
feature arith_leading_zero <<'EOF'
x=010
echo $((x + 1))
EOF

# `echo` and a backslash: a tab in the output means the built-in interpreted the escape.
feature echo_escape <<'EOF'
x=$(echo 'a\tb')
case $x in
  a?b) echo interpreted ;;
  *) echo literal ;;
esac
EOF

# Brace expansion: print what `echo {a,b}` produced.
feature brace_expansion <<'EOF'
echo {a,b}
EOF

# Splitting of an unquoted parameter: print the number of fields.
feature unquoted_split <<'EOF'
v='a b'
set -- $v
echo $#
EOF

# `$10`: print what the shell reads after the digit 1.
feature positional_ten <<'EOF'
set -- a b c d e f g h i j
echo $10
EOF

# ERR pseudo-signal: accepted by `trap` or not.
feature err_trap <<'EOF'
trap : ERR && echo yes || echo no
EOF

# Arithmetic command: dash and friends parse this as two nested subshells running a command `1`.
feature arith_command <<'EOF'
(( 1 + 1 == 2 )) && echo yes || echo no
EOF

# Process substitution: yash treats `<(...)` as a redirection, so it reads only the last one.
feature process_subst <<'EOF'
echo $(cat <(echo a) <(echo b))
EOF

# Parameter transformation `@Q`: the quoted form must re-enter the shell as the original value.
feature transform_quote <<'EOF'
x='a b'
y=${x@Q}
eval "z=$y"
[ "$z" = "$x" ] && echo roundtrip || echo mismatch
EOF

# Substitution in a parameter expansion: print the replaced value.
feature pattern_substitution <<'EOF'
v=aXa
echo "${v//a/b}"
EOF

if [ -n "$want" ] && [ "$seen" != 1 ]; then
  echo "probe.sh: unknown feature: $want" >&2
  exit 2
fi
