#!/bin/sh
# count_execs.sh MODE N DIR: sum the integers 1..N three ways and count the processes each way starts.
#
# DIR is a scratch directory the caller owns. The script writes wrapper programs for expr and awk
# into it; each wrapper appends one line to a log and then execs the real program, so the number of
# log lines is the number of times the shell had to start that program (fork plus execve).
# Wrappers are called by absolute path so that a shell with a builtin expr cannot skip the exec.
#
#   sum-expr    one expr per record: s=$(expr "$s" + "$v")
#   sum-arith   shell arithmetic: s=$((s + v)), no process
#   sum-awk     one awk for the whole file
#
# Output: sum=<total> execs=<number of wrapper runs>

mode=${1:?usage: count_execs.sh MODE N DIR}
n=${2:?usage: count_execs.sh MODE N DIR}
dir=${3:?usage: count_execs.sh MODE N DIR}

EXEC_LOG=$dir/exec.log
export EXEC_LOG
: >"$EXEC_LOG"

make_wrapper() {
  real=$(command -v "$1") || exit 1
  # shellcheck disable=SC2016 # the wrapper text is written literally; its $0 and $@ expand when it runs
  printf '#!/bin/sh\nprintf "%%s\\n" "$0" >>"$EXEC_LOG"\nexec '\''%s'\'' "$@"\n' "$real" >"$dir/$1"
  chmod +x "$dir/$1"
}
make_wrapper expr
make_wrapper awk

input=$dir/input
: >"$input"
i=1
while [ "$i" -le "$n" ]; do
  printf '%s\n' "$i" >>"$input"
  i=$((i + 1))
done
: >"$EXEC_LOG"

s=0
case $mode in
  sum-expr)
    while read -r v; do
      s=$("$dir/expr" "$s" + "$v")
    done <"$input"
    ;;
  sum-arith)
    while read -r v; do
      s=$((s + v))
    done <"$input"
    ;;
  sum-awk)
    # shellcheck disable=SC2016 # the awk program is single-quoted on purpose
    s=$("$dir/awk" '{ s += $1 } END { print s }' "$input")
    ;;
  *)
    echo "count_execs.sh: unknown mode: $mode" >&2
    exit 2
    ;;
esac

execs=$(awk 'END { print NR }' "$EXEC_LOG")
echo "sum=$s execs=$execs"
