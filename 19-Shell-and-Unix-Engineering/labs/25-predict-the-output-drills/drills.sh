#!/bin/sh
# drills.sh: each drill is a handful of snippets whose output a candidate is asked to predict.
# The script runs every snippet in a child subshell and prints "label: output [status]",
# so the printed line is the model answer for the shell that ran it.
# Usage: drills.sh NAME     (NAME: glob ifs scope errexit status echo prefix arith case heredoc trap func)
# shellcheck disable=SC2016 # the probes are single-quoted code that the shell under test expands
# Scratch files go under $TMPDIR (the lab tests point it at $BATS_TEST_TMPDIR).

# show: the standard probe: argument count, then each argument between angle brackets.
show() {
  printf '%d args:' "$#"
  if [ "$#" -gt 0 ]; then
    printf ' <%s>' "$@"
  fi
  printf '\n'
}

# try LABEL CODE: run CODE in a subshell, print its stdout (newlines shown as "/") and exit status on one line.
# The explicit exit runs an EXIT trap set inside eval under posh 0.14.1, which skips it on implicit subshell return.
try() {
  out=$({
    eval "$2"
    exit "$?"
  } 2>/dev/null)
  st=$?
  out=$(printf "%s" "$out" | tr "\n" "/")
  printf '%s: %s [%d]\n' "$1" "$out" "$st"
}

drill_glob() {
  d=$(mktemp -d "${TMPDIR:-/tmp}/drill.XXXXXX") || exit 1
  : >"$d/a.txt"
  : >"$d/b.txt"
  cd "$d" || exit 1
  v='*.txt'
  export v
  try unquoted 'show $v'
  try quoted 'show "$v"'
  try literal 'show "*.txt"'
  try noglob 'set -f; show $v'
  try assign-quoted 'x=*.txt; show "$x"'
  try assign-unquoted 'x=*.txt; echo "$x"'
  try empty 'e=; show $e'
  try empty-quoted 'e=; show "$e"'
  cd / || exit 1
  rm -rf "$d"
}

drill_ifs() {
  try colon-lead 'IFS=:; x=":a::b:"; show $x'
  try mixed 'IFS=": "; x="a : b"; show $x'
  try blanks 'x="   "; show $x'
  try star-colon 'IFS=:; set -- "a b" c; show "$*"'
  try at-colon 'IFS=:; set -- "a b" c; show "$@"'
  try star-unquoted 'IFS=:; set -- "a b" c; show $*'
  try star-unset 'unset IFS; set -- a b c; show "$*"'
  try at-none 'set --; show "$@"'
  try at-embedded 'set -- a b; show "x$@y"'
}

drill_scope() {
  try pipe-read 'printf "a\nb\n" | while read l; do n=$l; done; echo "${n-unset}"'
  try pipe-read-brace 'echo hi | { read x; echo "in:$x"; }; echo "out:${x-unset}"'
  try subshell 'x=0; (x=1); echo "$x"'
  try group 'x=0; { x=2; }; echo "$x"'
  try cmdsub 'x=0; y=$(x=5; echo "$x"); echo "$x $y"'
  try pid 'a=$$; b=$(echo $$); [ "$a" = "$b" ] && echo same'
  try cd 'p=$(pwd); (cd /); [ "$p" = "$(pwd)" ] && echo kept'
}

drill_errexit() {
  try and-list 'set -e; false && true; echo reached'
  try func-or 'set -e; f() { false; echo in-f; }; f || echo failed'
  try pipe-sub 'set -e; (false; echo one) | cat; echo two'
  try cmdsub-arg 'set -e; echo $(false; echo one) two'
  try assign-cmdsub 'set -e; x=$(false); echo reached'
  try bang 'set -e; ! true; echo after-bang'
  try if-cond 'set -e; if false; then :; fi; echo after-if'
  try last-and 'set -e; true && false; echo reached'
}

drill_status() {
  try assign 'x=$(exit 3); echo $?'
  try two-assign 'x=$(exit 3) y=$(exit 4); echo $?'
  try export 'export x=$(exit 3); echo $?'
  try bang-true '! true; echo $?'
  try bang-false '! false; echo $?'
  try pipe-last 'false | true; echo $?'
  try pipe-first 'true | false; echo $?'
  try pipefail 'set -o pipefail; false | true; echo $?'
  try signal 'sh -c "kill -TERM \$\$"; echo $?'
}

drill_echo() {
  try echo-escape 'echo "a\tb"'
  try echo-n 'echo -n x; echo y'
  try printf-escape 'printf "%s\n" "a\tb"'
  try printf-format 'printf "a\tb\n"'
  try printf-recycle 'printf "<%s>" a b c; echo'
  try printf-none 'printf "<%s>"; echo'
}

drill_prefix() {
  try special 'x=1 :; echo "${x-unset}"'
  try external 'x=1 true; echo "${x-unset}"'
  try function 'f() { :; }; x=1 f; echo "${x-unset}"'
  try child 'x=1 sh -c "echo \$x"'
  try child-order 'x=1; x=2 sh -c "echo \$x"; echo $x'
  try expand-order 'x=1 y=$x; echo "${y-unset}"'
  try cmdword-order 'x=1; x=2 echo $x'
}

drill_arith() {
  try div 'echo $((7 / 2)) $((-7 / 2)) $((-7 % 3)) $((7 % -3))'
  try shift 'echo $((1 << 3)) $((-8 >> 1))'
  try logic 'echo $((3 && 0)) $((0 || 5)) $((!7))'
  try leading-zero 'm=010; echo $((m + 1))'
  try ternary 'echo $((1 ? 2 : 3))'
}

drill_case() {
  try glob 'p="a*"; case abc in $p) echo glob;; *) echo none;; esac'
  try quoted 'p="a*"; case abc in "$p") echo glob;; *) echo none;; esac'
  try literal 'p="a*"; case "a*" in "$p") echo literal;; *) echo none;; esac'
  try first-wins 'case a in a) echo one;; a) echo two;; esac'
  try empty 'case "" in "") echo empty;; *) echo other;; esac'
}

drill_heredoc() {
  try plain 'x=1; cat <<EOF
v=$x \$x $((1 + 1))
EOF'
  try quoted 'x=1; cat <<"EOF"
v=$x \$x $((1 + 1))
EOF'
  try tabs 'cat <<-EOF
	indented
	EOF'
}

drill_trap() {
  try exit-trap 'trap "echo T" EXIT; (echo sub)'
  try exit-status 'trap "echo T" EXIT; exit 4'
  try exit-in-trap 'trap "exit 9" EXIT; exit 4'
}

drill_func() {
  try global 'f() { x=2; }; x=1; f; echo "$x"'
  try args 'f() { echo "$1"; }; set -- outer; f inner; echo "$1"'
  try return 'f() { return 3; }; f; echo $?'
  try recursion 'f() { n=$1; [ "$n" -gt 0 ] && f $((n - 1)); echo "$n"; }; f 2'
}

case ${1-} in
  glob | ifs | scope | errexit | status | echo | prefix | arith | case | heredoc | trap | func)
    "drill_$1"
    ;;
  *)
    printf 'usage: drills.sh glob|ifs|scope|errexit|status|echo|prefix|arith|case|heredoc|trap|func\n' >&2
    exit 2
    ;;
esac
