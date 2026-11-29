#!/bin/sh
# demo: the output shown in the "Worked example" section of the note.
# Usage: demo.sh SEEKCTL V6GLOB SHOWARGS [SHELL [ARG...]]
# SHELL reads loopdump.sh on standard input (default: sh).
set -eu
LC_ALL=C
export LC_ALL
SEEKCTL=$1
V6GLOB=$2
SHOWARGS=$3
shift 3
if [ "$#" -eq 0 ]; then
  set -- sh
fi
export SEEKCTL
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/tpws-demo.XXXXXX")
trap 'cd /; rm -rf "$work"' EXIT
cd "$work"

echo '== loopdump a b c, with the script on standard input'
{
  printf 'set -- a b c\n'
  cat "$here/loopdump.sh"
} >loopdump.in
loop_status=0
"$@" <loopdump.in || loop_status=$?
case $loop_status in
  0 | 3) ;;
  *) exit "$loop_status" ;;
esac

mkdir neg
: >neg/'!'
: >neg/a
: >neg/b
cd neg
echo '== [!a] over the files !, a, b'
port=$("$V6GLOB" "$SHOWARGS" '[!a]' 2>&1) || true
echo "v6glob: $port"
shell=$("$SHOWARGS" [!a])
echo "shell:  $shell"
cd ..

mkdir -p tree/d1 tree/d2
: >tree/d1/f
: >tree/d2/f
cd tree
echo '== d*/f over d1/f and d2/f'
port=$("$V6GLOB" "$SHOWARGS" 'd*/f' 2>&1) || true
echo "v6glob: $port"
shell=$("$SHOWARGS" d*/f)
echo "shell:  $shell"
exit "$loop_status"
