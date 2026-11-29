#!/bin/sh
# v1978.sh: a transcript of the shell language as Bourne described it in 1978.
# Every executable line uses only shell constructs the Seventh Edition sh had: no functions, no
# $(...), no "!", no "set --", no colon forms of ${...}, no "[" or "[[", no arithmetic.
# (The external utilities printf and sh are not V7 shell syntax.)
# (The # comment lines are for the reader; the V7 sh did not treat # as a comment.)
# Usage: v1978.sh
# shellcheck disable=SC2016,SC2034,SC2086,SC2121,SC2154,SC2162,SC2248 # 1978 idioms on purpose: unquoted expansions, set, read without -r, single-quoted text for eval

echo "1 default: ${d-A} ${d=B} ${d-C}"

n=
echo "2 null versus unset: [${n-unset}] [${n+set}] [${u-unset}] [${u+set}]"

if (: ${must?missing}) 2>/dev/null; then
  echo "3 question form: continued"
else
  echo "3 question form: abandoned"
fi

X='$x'
x=pqr
echo "4 no rescan:" $X
eval echo "4 eval:" $X

for w in x y z a.c; do
  case $w in
    x | y) echo "5 $w: alternative" ;;
    *.c) echo "5 $w: c file" ;;
    *) echo "5 $w: default" ;;
  esac
done

for i in 1 2 3; do
  for j in a b; do
    if test "$i" = 2; then continue 2; fi
    if test "$i" = 3; then break 2; fi
    echo "6 $i$j"
  done
done

n=
while
  n=${n}x
  test "$n" != xxx
do
  echo "7 loop $n"
done

user=fred
cat <<EOF2
8 here: $user \$user
EOF2
cat <<'EOF2'
8 raw: $user \$user
EOF2

read a b <<EOF2
one two three
EOF2
echo "9 read: $a|$b"

(
  trap 'echo "10 trap: bye"' 0
  echo "10 trap: hi"
)
(exit 3)
echo "10 status: $?"
(
  trap 'echo "11 SHOULD NOT PRINT"' 0
  trap 0
  echo "11 trap reset"
)

V1978=450 sh -c 'echo "12 env: $V1978"'
echo "12 after: ${V1978-unset}"

set a b c
echo "13 $# $* $2"
shift
echo "13 $# $*"

eval 'd=`echo /usr/fred/bin`'
echo "14 cmd: $d"
eval 'e=`printf "x\n\n\n"`'
echo "14 trailing: [$e]"

r=1
readonly r
if (r=2) 2>/dev/null; then
  echo "15 readonly: writable"
else
  echo "15 readonly: protected"
fi

echo 16 caret: x ^ y
