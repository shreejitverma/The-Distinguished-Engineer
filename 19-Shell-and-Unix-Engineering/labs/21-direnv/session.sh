#!/bin/sh
# Plays an interactive shell with the direnv hook, in whatever shell runs this script.
# At each "prompt" it evaluates the output of `direnv export bash`, which is exactly what the
# bash hook evaluates, so the shell under test must parse direnv's output the way a real session would.
# usage: session.sh ROOT
# shellcheck source=SCRIPTDIR/isolate.sh
. "${0%/*}/isolate.sh"
root=$(cd "$1" && pwd -P) || exit 2
lab_isolate "$root"
mkdir -p "$root/proj" "$root/elsewhere"
printf 'export FOO=foo\nexport COLON=a:b\n' >"$root/proj/.envrc"

# prompt: one hook run; stderr of every run accumulates in stderr.txt.
: >"$root/stderr.txt"
prompt() {
  out=$(direnv export bash 2>>"$root/stderr.txt")
  eval "$out"
}

cd "$root/proj" || exit 2
direnv allow
prompt
echo "loaded: FOO=${FOO-unset} COLON=${COLON-unset}"
prompt # the next prompt in the same directory: nothing changed, so it prints nothing
cd "$root/elsewhere" || exit 2
prompt
echo "left: FOO=${FOO-unset} COLON=${COLON-unset}"
reverts=$(grep -c 'Revert() failed' "$root/stderr.txt")
echo "revert_failed=$reverts"
