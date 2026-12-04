#!/bin/sh
# `direnv exec` from any POSIX shell: the .envrc is evaluated by bash whatever shell calls direnv,
# an unapproved .envrc stops the command, and the command's exit status is the caller's status.
# usage: exec-probe.sh ROOT
# shellcheck source=SCRIPTDIR/isolate.sh
. "${0%/*}/isolate.sh"
root=$(cd "$1" && pwd -P) || exit 2
lab_isolate "$root"
mkdir -p "$root/proj"
cat >"$root/proj/.envrc" <<'RC'
arr=(1 2)
[[ ${arr[1]} == 2 ]] && export BASHISM=ok
export FOO=foo
RC
cd "$root/proj" || exit 2
# shellcheck disable=SC2016 # the expansions belong to the child shell
direnv exec . /bin/sh -c 'echo "ran-while-blocked FOO=$FOO"' 2>/dev/null
echo "blocked_status=$?"
direnv allow
# shellcheck disable=SC2016 # the expansions belong to the child shell
direnv exec . /bin/sh -c 'echo "FOO=$FOO BASHISM=$BASHISM"; exit 7' 2>/dev/null
echo "loaded_status=$?"
