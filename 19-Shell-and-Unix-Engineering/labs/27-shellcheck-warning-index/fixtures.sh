#!/bin/sh
# Print the fixture for one ShellCheck code: the smallest script that draws the code (bad) and a repaired
# script that no longer draws it (fix).
# The bad forms are deliberately defective, so they live here as text and are scanned only after being
# written to a scratch file; the gate never lints them.
# usage: fixtures.sh CODE bad|fix

# shellcheck disable=SC2016 # every fixture is literal text, never expanded here

set -u

usage() {
  printf 'usage: %s CODE bad|fix\n' "$0" >&2
  exit 2
}

[ "$#" -eq 2 ] || usage

# emit LINE...: print each argument on its own line.
emit() {
  printf '%s\n' "$@"
}

case $1.$2 in
  # Expansion safety and quoting
  SC2086.bad) emit '#!/bin/bash' 'echo $1' ;;
  SC2086.fix) emit '#!/bin/bash' 'echo "$1"' ;;
  SC2046.bad) emit '#!/bin/bash' 'ls $(date)' ;;
  SC2046.fix) emit '#!/bin/bash' 'ls "$(date)"' ;;
  SC2048.bad) emit '#!/bin/bash' 'for a in $*; do echo "$a"; done' ;;
  SC2048.fix) emit '#!/bin/bash' 'for a in "$@"; do echo "$a"; done' ;;
  SC2068.bad) emit '#!/bin/bash' 'ls $@' ;;
  SC2068.fix) emit '#!/bin/bash' 'ls "$@"' ;;
  SC2145.bad) emit '#!/bin/bash' 'echo "args: $@"' ;;
  SC2145.fix) emit '#!/bin/bash' 'echo "args: $*"' ;;
  SC2035.bad) emit '#!/bin/bash' 'cat *.txt' ;;
  SC2035.fix) emit '#!/bin/bash' 'cat ./*.txt' ;;
  SC2045.bad) emit '#!/bin/bash' 'for f in $(ls); do echo "$f"; done' ;;
  SC2045.fix) emit '#!/bin/bash' 'for f in ./*; do echo "$f"; done' ;;
  SC2012.bad) emit '#!/bin/bash' 'ls -t | head -1' ;;
  SC2012.fix) emit '#!/bin/bash' 'find . -maxdepth 1 -type f -print' ;;
  SC2010.bad) emit '#!/bin/bash' 'ls | grep foo' ;;
  SC2010.fix) emit '#!/bin/bash' 'printf "%s\n" ./*foo*' ;;
  SC2013.bad) emit '#!/bin/bash' 'for w in $(cat list); do echo "$w"; done' ;;
  SC2013.fix) emit '#!/bin/bash' 'while IFS= read -r w; do echo "$w"; done <list' ;;
  SC2206.bad) emit '#!/bin/bash' 'v="a b"' 'arr=($v)' 'echo "${arr[@]}"' ;;
  SC2206.fix) emit '#!/bin/bash' 'v="a b"' 'read -r -a arr <<<"$v"' 'echo "${arr[@]}"' ;;
  SC2207.bad) emit '#!/bin/bash' 'arr=($(date))' 'echo "${arr[@]}"' ;;
  SC2207.fix) emit '#!/bin/bash' 'mapfile -t arr < <(date)' 'echo "${arr[@]}"' ;;
  SC2294.bad) emit '#!/bin/bash' 'eval "$@"' ;;
  SC2294.fix) emit '#!/bin/bash' '"$@"' ;;
  SC2295.bad) emit '#!/bin/bash' 'x=abc; p=a' 'echo "${x#$p}"' ;;
  SC2295.fix) emit '#!/bin/bash' 'x=abc; p=a' 'echo "${x#"$p"}"' ;;
  SC2140.bad) emit '#!/bin/bash' 'echo "a"b"c"' ;;
  SC2140.fix) emit '#!/bin/bash' 'echo "abc"' ;;
  SC2089.bad) emit '#!/bin/bash' "v=\"'a b'\"" 'ls $v' ;;
  SC2089.fix) emit '#!/bin/bash' "v=('a b')" 'ls "${v[@]}"' ;;
  SC2124.bad) emit '#!/bin/bash' 'v=$@' 'echo "$v"' ;;
  SC2124.fix) emit '#!/bin/bash' 'v=("$@")' 'echo "${v[@]}"' ;;
  SC2125.bad) emit '#!/bin/bash' 'v={a,b}' 'echo "$v"' ;;
  SC2125.fix) emit '#!/bin/bash' 'v=(a b)' 'echo "${v[@]}"' ;;
  SC2070.bad) emit '#!/bin/bash' '[ -n $x ]' ;;
  SC2070.fix) emit '#!/bin/bash' '[ -n "$x" ]' ;;
  SC2157.bad) emit '#!/bin/bash' '[ -z "abc" ]' ;;
  SC2157.fix) emit '#!/bin/bash' '[ -z "$x" ]' ;;
  SC2166.bad) emit '#!/bin/bash' '[ "$a" = 1 -a "$b" = 2 ]' ;;
  SC2166.fix) emit '#!/bin/bash' '[ "$a" = 1 ] && [ "$b" = 2 ]' ;;
  # Exit status and control flow
  SC2155.bad) emit '#!/bin/bash' 'export x=$(date)' ;;
  SC2155.fix) emit '#!/bin/bash' 'x=$(date)' 'export x' ;;
  SC2181.bad) emit '#!/bin/bash' 'date' 'if [ $? -ne 0 ]; then echo bad; fi' ;;
  SC2181.fix) emit '#!/bin/bash' 'if ! date; then echo bad; fi' ;;
  SC2164.bad) emit '#!/bin/bash' 'cd /tmp' 'echo hi' ;;
  SC2164.fix) emit '#!/bin/bash' 'cd /tmp || exit 1' 'echo hi' ;;
  SC2015.bad) emit '#!/bin/bash' 'grep -q x f && cp a b || rm c' ;;
  SC2015.fix) emit '#!/bin/bash' 'if grep -q x f; then cp a b; else rm c; fi' ;;
  SC2005.bad) emit '#!/bin/bash' 'echo "$(date)"' ;;
  SC2005.fix) emit '#!/bin/bash' 'date' ;;
  SC2091.bad) emit '#!/bin/bash' '$(echo ls)' ;;
  SC2091.fix) emit '#!/bin/bash' 'out=$(echo ls)' 'echo "$out"' ;;
  SC2216.bad) emit '#!/bin/bash' 'find . | rm -f' ;;
  SC2216.fix) emit '#!/bin/bash' 'find . -type f -exec rm -f {} +' ;;
  SC2217.bad) emit '#!/bin/bash' 'echo hi < date' ;;
  SC2217.fix) emit '#!/bin/bash' 'cat < date' ;;
  SC2024.bad) emit '#!/bin/bash' 'sudo echo hi > /etc/x' ;;
  SC2024.fix) emit '#!/bin/bash' 'echo hi | sudo tee /etc/x >/dev/null' ;;
  SC2094.bad) emit '#!/bin/bash' 'tr a b < f > f' ;;
  SC2094.fix) emit '#!/bin/bash' 'tr a b < f > f.new && mv f.new f' ;;
  # Dataflow and variable lifecycle
  SC2034.bad) emit '#!/bin/bash' 'unused=1' ;;
  SC2034.fix) emit '#!/bin/bash' 'used=1' 'echo "$used"' ;;
  SC2154.bad) emit '#!/bin/bash' 'echo "$undefined_var"' ;;
  SC2154.fix) emit '#!/bin/bash' 'defined_var=1' 'echo "$defined_var"' ;;
  SC2153.bad) emit '#!/bin/bash' 'MYVAR=1' 'echo "$MY_VAR"' ;;
  SC2153.fix) emit '#!/bin/bash' 'MY_VAR=1' 'echo "$MY_VAR"' ;;
  SC2128.bad) emit '#!/bin/bash' 'a=(x y)' 'echo $a' ;;
  SC2128.fix) emit '#!/bin/bash' 'a=(x y)' 'echo "${a[@]}"' ;;
  SC2178.bad) emit '#!/bin/bash' 'a=(x y)' 'a=z' 'echo "${a[@]}"' ;;
  SC2178.fix) emit '#!/bin/bash' 'a=(x y)' 'a=(z)' 'echo "${a[@]}"' ;;
  SC2030.bad) emit '#!/bin/bash' 'echo x | read -r v' 'echo "$v"' ;;
  SC2030.fix) emit '#!/bin/bash' 'read -r v <<<x' 'echo "$v"' ;;
  SC2031.bad) emit '#!/bin/bash' 'v=1' '(v=2)' 'echo "$v"' ;;
  SC2031.fix) emit '#!/bin/bash' 'v=1' 'v=2' 'echo "$v"' ;;
  SC2119.bad) emit '#!/bin/bash' 'f() { echo "$1"; }' 'f' ;;
  SC2119.fix) emit '#!/bin/bash' 'f() { echo "$1"; }' 'f x' ;;
  SC2120.bad) emit '#!/bin/bash' 'f() { echo "$1"; }' 'f' ;;
  SC2120.fix) emit '#!/bin/bash' 'f() { echo "$1"; }' 'f x' ;;
  # Evaluation time
  SC2064.bad) emit '#!/bin/bash' 'd=$(mktemp -d)' 'trap "rm -r $d" EXIT' ;;
  SC2064.fix) emit '#!/bin/bash' 'd=$(mktemp -d)' "trap 'rm -r \"\$d\"' EXIT" ;;
  SC2016.bad) emit '#!/bin/bash' "echo '\$HOME'" ;;
  SC2016.fix) emit '#!/bin/bash' 'echo "$HOME"' ;;
  SC2029.bad) emit '#!/bin/bash' 'ssh host "echo $HOME"' ;;
  SC2029.fix) emit '#!/bin/bash' "ssh host 'echo \$HOME'" ;;
  SC2115.bad) emit '#!/bin/bash' 'rm -r "$d/"*' ;;
  SC2115.fix) emit '#!/bin/bash' 'rm -r "${d:?}/"*' ;;
  SC2059.bad) emit '#!/bin/bash' 'n=x' 'printf "hello $n\n"' ;;
  SC2059.fix) emit '#!/bin/bash' 'n=x' "printf 'hello %s\\n' \"\$n\"" ;;
  # Reachability
  SC2317.bad) emit '#!/bin/bash' 'exit 0' 'echo unreachable' ;;
  SC2317.fix) emit '#!/bin/bash' 'echo reachable' 'exit 0' ;;
  SC2329.bad) emit '#!/bin/bash' 'f() { echo hi; }' 'exit 0' ;;
  SC2329.fix) emit '#!/bin/bash' 'f() { echo hi; }' 'f' 'exit 0' ;;
  # Parser notes, source following, and shebangs
  SC1090.bad) emit '#!/bin/bash' '. "$1"' ;;
  SC1090.fix) emit '#!/bin/bash' '# shellcheck source=/dev/null' '. "$1"' ;;
  SC1091.bad) emit '#!/bin/bash' '. ./nonexistent.sh' ;;
  SC1091.fix) emit '#!/bin/bash' '# shellcheck source=/dev/null' '. ./nonexistent.sh' ;;
  SC1017.bad) printf '#!/bin/bash\r\necho hi\r\n' ;;
  SC1017.fix) emit '#!/bin/bash' 'echo hi' ;;
  SC1007.bad) emit '#!/bin/bash' 'a= echo hi' ;;
  SC1007.fix) emit '#!/bin/bash' "a='' echo hi" ;;
  SC1035.bad) emit '#!/bin/bash' 'if [-f x ]; then echo; fi' ;;
  SC1035.fix) emit '#!/bin/bash' 'if [ -f x ]; then echo; fi' ;;
  SC2148.bad) emit 'echo hi' ;;
  SC2148.fix) emit '#!/bin/sh' 'echo hi' ;;
  SC2283.bad) emit '#!/bin/bash' 'a = 1' ;;
  SC2283.fix) emit '#!/bin/bash' 'a=1' 'echo "$a"' ;;
  SC2113.bad) emit '#!/bin/sh' 'function g { :; }' ;;
  SC2113.fix) emit '#!/bin/sh' 'g() { :; }' ;;
  # Dialect support: constructs POSIX sh leaves undefined (scanned as sh)
  SC3003.bad) emit '#!/bin/sh' "echo \$'a'" ;;
  SC3003.fix) emit '#!/bin/sh' 'echo a' ;;
  SC3009.bad) emit '#!/bin/sh' 'echo {a,b}' ;;
  SC3009.fix) emit '#!/bin/sh' 'echo a b' ;;
  SC3010.bad) emit '#!/bin/sh' '[[ a = a ]]' ;;
  SC3010.fix) emit '#!/bin/sh' '[ a = a ]' ;;
  SC3011.bad) emit '#!/bin/sh' 'cat <<< hi' ;;
  SC3011.fix) emit '#!/bin/sh' 'echo hi | cat' ;;
  SC3014.bad) emit '#!/bin/sh' '[ a == a ]' ;;
  SC3014.fix) emit '#!/bin/sh' '[ a = a ]' ;;
  SC3018.bad) emit '#!/bin/sh' 'i=1' 'echo $((i++))' ;;
  SC3018.fix) emit '#!/bin/sh' 'i=1' 'i=$((i + 1))' 'echo "$i"' ;;
  SC3020.bad) emit '#!/bin/sh' 'echo hi &> /dev/null' ;;
  SC3020.fix) emit '#!/bin/sh' 'echo hi >/dev/null 2>&1' ;;
  SC3024.bad) emit '#!/bin/sh' 'a=1' 'a+=2' ;;
  SC3024.fix) emit '#!/bin/sh' 'a=1' 'a=${a}2' ;;
  SC3028.bad) emit '#!/bin/sh' 'echo "$RANDOM"' ;;
  SC3028.fix) emit '#!/bin/sh' "awk 'BEGIN { srand(); print int(rand() * 32768) }'" ;;
  SC3030.bad) emit '#!/bin/sh' 'a=(x y)' ;;
  SC3030.fix) emit '#!/bin/sh' 'set -- x y' ;;
  SC3037.bad) emit '#!/bin/sh' 'echo -n hi' ;;
  SC3037.fix) emit '#!/bin/sh' "printf '%s' hi" ;;
  SC3043.bad) emit '#!/bin/sh' 'f() { local x=1; echo "$x"; }' ;;
  SC3043.fix) emit '#!/bin/sh' 'f() { x_f=1; echo "$x_f"; }' ;;
  SC3045.bad) emit '#!/bin/sh' 'read -n 1 x' ;;
  SC3045.fix) emit '#!/bin/sh' 'read x' ;;
  SC3054.bad) emit '#!/bin/sh' 'echo "${a[@]}"' ;;
  SC3054.fix) emit '#!/bin/sh' 'echo "$*"' ;;
  SC3057.bad) emit '#!/bin/sh' 'x=abc' 'echo "${x:1:1}"' ;;
  SC3057.fix) emit '#!/bin/sh' 'x=abc' 'echo "$x" | cut -c2' ;;
  SC3060.bad) emit '#!/bin/sh' 'x=abc' 'echo "${x/a/b}"' ;;
  SC3060.fix) emit '#!/bin/sh' 'x=abc' 'echo "$x" | sed s/a/b/' ;;
  # Legacy style and read semantics
  SC2006.bad) emit '#!/bin/bash' 'x=`date`' 'echo "$x"' ;;
  SC2006.fix) emit '#!/bin/bash' 'x=$(date)' 'echo "$x"' ;;
  SC2162.bad) emit '#!/bin/bash' 'read line' 'echo "$line"' ;;
  SC2162.fix) emit '#!/bin/bash' 'read -r line' 'echo "$line"' ;;
  SC2009.bad) emit '#!/bin/bash' 'ps aux | grep foo' ;;
  SC2009.fix) emit '#!/bin/bash' 'pgrep foo' ;;
  # Optional checks (each needs its own -o NAME)
  SC2002.bad) emit '#!/bin/bash' 'cat f | wc -l' ;;
  SC2002.fix) emit '#!/bin/bash' 'wc -l < f' ;;
  SC2248.bad) emit '#!/bin/bash' 'x=1' 'echo $x' ;;
  SC2248.fix) emit '#!/bin/bash' 'x=1' 'echo "$x"' ;;
  SC2249.bad) emit '#!/bin/bash' 'case $1 in a) : ;; esac' ;;
  SC2249.fix) emit '#!/bin/bash' 'case $1 in a) : ;; *) : ;; esac' ;;
  SC2250.bad) emit '#!/bin/bash' 'x=1' 'echo "$x"' ;;
  SC2250.fix) emit '#!/bin/bash' 'x=1' 'echo "${x}"' ;;
  SC2292.bad) emit '#!/bin/bash' '[ -f x ]' ;;
  SC2292.fix) emit '#!/bin/bash' '[[ -f x ]]' ;;
  SC2230.bad) emit '#!/bin/bash' 'which ls' ;;
  SC2230.fix) emit '#!/bin/bash' 'command -v ls' ;;
  SC2310.bad) emit '#!/bin/bash' 'set -e' 'f() { false; echo f-ran; }' 'if f; then :; fi' ;;
  SC2310.fix) emit '#!/bin/bash' 'set -e' 'f() { false; echo f-ran; }' 'f' ;;
  SC2311.bad) emit '#!/bin/bash' 'set -e' 'f() { false; echo f-ran; }' 'x=$(f)' 'echo "$x"' ;;
  SC2311.fix) emit '#!/bin/bash' 'set -e' 'shopt -s inherit_errexit' 'f() { false; echo f-ran; }' 'x=$(f)' 'echo "$x"' ;;
  SC2312.bad) emit '#!/bin/bash' 'x=$(false)$(true)' 'echo "$x"' ;;
  SC2312.fix) emit '#!/bin/bash' 'a=$(false)' 'b=$(true)' 'echo "$a$b"' ;;
  *) usage ;;
esac
