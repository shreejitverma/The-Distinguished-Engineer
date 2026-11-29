#!/bin/sh
# Probe for the runtime facts behind index rows that no sibling lab covers.
# Each mode runs the hazardous form and the repaired form side by side and prints computed key=value lines.
# The hazardous forms are deliberate, so each carries a disable comment naming the code it triggers.
# usage: probe.sh MODE
#   pipeline   SC2030 SC2031: a variable set in a pipeline stage or a subshell
#   printfmt   SC2059: data used as a printf format
#   emptyglob  SC2115: an empty variable in front of a glob, and the :? guard
#   embedded   SC2145: "$@" embedded in a larger word
#   lsnewline  SC2012: ls output and a file name that contains a newline
#   truncate   SC2094: a redirection truncates the file before the command reads it
#   testargs   SC2070: an unquoted empty variable in a one-argument test
#   redirect   SC2024: the calling shell opens a redirection target, not the command
#   dialect    SC3xxx: which constructs POSIX leaves undefined the shell under test accepts

# shellcheck disable=SC2016,SC2030,SC2031 # the pipeline mode shows these codes on purpose, and the dialect strings are eval text

set -u

usage() {
  printf 'usage: %s pipeline|printfmt|emptyglob|embedded|lsnewline|truncate|testargs|redirect|dialect\n' "$0" >&2
  exit 2
}

[ "$#" -eq 1 ] || usage
mode=$1

# The modes that touch files work in a scratch directory under TMPDIR, removed on exit.
# The trap is set here, not in a function, because zsh runs an EXIT trap set in a function when that function returns.
case $mode in
  lsnewline | truncate | redirect)
    dir=$(mktemp -d "${TMPDIR:-/tmp}/index-probe.XXXXXX") || exit 1
    trap 'rm -rf "$dir"' EXIT
    ;;
  *) ;;
esac

# count ARG...: print the number of arguments it received.
count() {
  printf '%s' "$#"
}

# first ARG...: print the first argument.
first() {
  printf '%s' "$1"
}

mode_pipeline() {
  unset v
  # shellcheck disable=SC2030,SC2031 # deliberate hazard: the last stage may run in a subshell
  printf 'x\n' | read -r v
  printf 'pipe-var=%s\n' "${v-unset}"
  n=0
  # shellcheck disable=SC2030,SC2031 # deliberate hazard: the loop may run in a subshell
  printf '1\n2\n3\n' | while read -r i; do n=$((n + i)); done
  printf 'pipe-loop-sum=%s\n' "$n"
  n=0
  while read -r i; do n=$((n + i)); done <<EOF
1
2
3
EOF
  printf 'redirect-loop-sum=%s\n' "$n"
  v=1
  (v=2)
  # shellcheck disable=SC2031 # deliberate hazard: the parentheses make a subshell
  printf 'subshell-var=%s\n' "$v"
  # shellcheck disable=SC2031 # deliberate hazard: a command substitution is a subshell
  : "$(v=3)"
  printf 'cmdsubst-var=%s\n' "$v"
}

mode_printfmt() {
  # shellcheck disable=SC2016 # the single quotes keep the format characters literal on purpose
  conv='x%sy'
  # shellcheck disable=SC2059 # deliberate hazard: data as the format string
  bad=$(printf "$conv")
  good=$(printf '%s' "$conv")
  printf 'conv-bad-length=%s\n' "${#bad}"
  printf 'conv-good-length=%s\n' "${#good}"
  # shellcheck disable=SC2016 # a literal backslash and t, not a tab
  esc='a\tb'
  # shellcheck disable=SC2059 # deliberate hazard: data as the format string
  bad=$(printf "$esc")
  good=$(printf '%s' "$esc")
  printf 'escape-bad-length=%s\n' "${#bad}"
  printf 'escape-good-length=%s\n' "${#good}"
}

mode_emptyglob() {
  d=
  # shellcheck disable=SC2115 # deliberate hazard: the empty variable turns the pattern into /*
  set -- "$d/"*
  case $1 in
    /*) printf 'empty-var-pattern=rooted\n' ;;
    *) printf 'empty-var-pattern=other\n' ;;
  esac
  if [ "$#" -gt 0 ]; then
    printf 'rooted-matches=some\n'
  else
    printf 'rooted-matches=none\n'
  fi
  # The guard exits the subshell before the pattern is used.
  out=$(
    {
      set -- "${d:?}/"*
      printf 'reached\n'
    } 2>/dev/null
  )
  guard=$?
  if [ "$guard" -ne 0 ]; then
    printf 'guard-status=nonzero\n'
  else
    printf 'guard-status=zero\n'
  fi
  printf 'guard-output=<%s>\n' "$out"
}

mode_embedded() {
  set -- a b
  # shellcheck disable=SC2145 # deliberate hazard: "$@" next to other text
  n=$(count "x $@")
  printf 'at-fields=%s\n' "$n"
  # shellcheck disable=SC2145 # deliberate hazard: "$@" next to other text
  f=$(first "x $@")
  printf 'at-first=%s\n' "$f"
  n=$(count "x $*")
  printf 'star-fields=%s\n' "$n"
}

mode_lsnewline() {
  mkdir "$dir/files" || exit 1
  nl='
'
  : >"$dir/files/a${nl}b"
  : >"$dir/files/c"
  cd "$dir/files" || exit 1
  ls >"$dir/ls.out"
  n=0
  while IFS= read -r _; do
    n=$((n + 1))
  done <"$dir/ls.out"
  printf 'ls-lines=%s\n' "$n"
  set -- ./*
  printf 'glob-names=%s\n' "$#"
}

mode_truncate() {
  cd "$dir" || exit 1
  printf 'abc\n' >f
  # shellcheck disable=SC2094 # deliberate hazard: reading and writing the same file
  tr a b <f >f
  size=$(wc -c <f | tr -d ' ')
  printf 'redirect-size=%s\n' "$size"
  printf 'abc\n' >f
  tr a b <f >f.new && mv f.new f
  size=$(wc -c <f | tr -d ' ')
  printf 'temp-size=%s\n' "$size"
  content=$(cat f)
  printf 'temp-content=%s\n' "$content"
}

mode_testargs() {
  x=
  # shellcheck disable=SC2070,SC2086,SC2248 # deliberate hazard: the empty expansion vanishes, leaving a one-argument test
  [ -n $x ]
  printf 'unquoted-status=%s\n' "$?"
  [ -n "$x" ]
  printf 'quoted-status=%s\n' "$?"
}

mode_redirect() {
  env true >"$dir/created"
  if [ -e "$dir/created" ]; then
    printf 'target-created=yes\n'
  else
    printf 'target-created=no\n'
  fi
  if [ -s "$dir/created" ]; then
    printf 'target-written=yes\n'
  else
    printf 'target-written=no\n'
  fi
}

# try KEY CODE: run CODE in a subshell with errors hidden and print KEY=ok or KEY=fail.
try() {
  if (eval "$2") >/dev/null 2>&1; then
    printf '%s=ok\n' "$1"
  else
    printf '%s=fail\n' "$1"
  fi
}

mode_dialect() {
  # Every construct is a string for eval, so a shell that cannot parse it fails only that line.
  try dbracket '[[ a = a ]]'
  try local 'f() { local x=1; [ "$x" = 1 ]; }; f'
  try echo-n 'o=$(echo -n hi); [ "$o" = hi ]'
  try eqeq '[ a == a ]'
  try substr 'x=abc; [ "${x:1:1}" = b ]'
  try subst 'x=abc; [ "${x/a/b}" = bbc ]'
  try herestring 'read -r y <<<hi; [ "$y" = hi ]'
  try plus-assign 'a=1; a+=2; [ "$a" = 12 ]'
  try ansi-c "x=\$'a\\tb'; [ \${#x} -eq 3 ]"
  try brace 'set -- {a,b}; [ "$#" -eq 2 ]'
  try random '[ -n "${RANDOM-}" ]'
  try post-increment 'i=1; [ "$((i++))" -eq 1 ]'
}

case $mode in
  pipeline) mode_pipeline ;;
  printfmt) mode_printfmt ;;
  emptyglob) mode_emptyglob ;;
  embedded) mode_embedded ;;
  lsnewline) mode_lsnewline ;;
  truncate) mode_truncate ;;
  testargs) mode_testargs ;;
  redirect) mode_redirect ;;
  dialect) mode_dialect ;;
  *) usage ;;
esac
