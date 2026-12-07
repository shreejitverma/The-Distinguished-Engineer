#!/bin/sh
# characterize.sh FIXTURE SCRIPT
# Characterization harness: copy FIXTURE (a directory holding src/ and out/) into a fresh
# sandbox, run SCRIPT there as "$CHAR_SHELL SCRIPT SANDBOX/src SANDBOX/out" with TMPDIR set
# to SANDBOX/tmp, and print a record of what happened: exit status, whether stderr was empty,
# normalized stdout, the file tree, and the content of every published file.
# The record never contains a pid, a random name, or an absolute path, so two runs of
# behaviorally equal scripts print identical records.
# environment: CHAR_TMP (required) names an existing scratch directory outside FIXTURE;
#              CHAR_SHELL (default sh) is a command plus arguments split on spaces.
set -u
LC_ALL=C
export LC_ALL

[ $# -eq 2 ] || {
  echo 'usage: characterize.sh FIXTURE SCRIPT' >&2
  exit 64
}
fixture=$1
script=$2
base=${CHAR_TMP:?CHAR_TMP must name a scratch directory}

sandbox=$(mktemp -d "$base/char.XXXXXX") || exit 70
cp -R "$fixture"/. "$sandbox"/ || exit 70
mkdir "$sandbox/tmp" || exit 70
TMPDIR=$sandbox/tmp
export TMPDIR

# status is read-only in native zsh (an alias of ?), so the exit code lives in rc.
rc=0
# shellcheck disable=SC2086 # CHAR_SHELL is a command plus arguments, split on spaces like LAB_SHELL
(cd "$sandbox" && ${CHAR_SHELL:-sh} "$script" "$sandbox/src" "$sandbox/out") >"$base/stdout.$$" 2>"$base/stderr.$$" || rc=$?

normalize() {
  sed -e "s|$sandbox|<SANDBOX>|g" -e 's|stage\.[A-Za-z0-9]*|stage.<ID>|g'
}

printf 'status: %s\n' "$rc"
if [ -s "$base/stderr.$$" ]; then
  printf 'stderr: non-empty\n'
else
  printf 'stderr: empty\n'
fi
printf 'stdout:\n'
normalize <"$base/stdout.$$"
printf 'tree:\n'
(cd "$sandbox" && find src out tmp | sort) | normalize
printf 'files:\n'
# path is the array tied to PATH in native zsh, so the relative name lives in rel.
# The last stage of a pipeline runs in the current shell there, and assigning path would hide cat and rm.
(cd "$sandbox" && find out -type f | sort) | while IFS= read -r rel; do
  printf '== %s\n' "$rel"
  cat "$sandbox/$rel"
  # Command substitution strips one trailing newline, so a non-empty result means the file does not end in one.
  last=$(tail -c 1 "$sandbox/$rel")
  if [ -n "$last" ]; then
    printf '\n\\ No newline at end of file\n'
  fi
done

rm -rf "$sandbox" "$base/stdout.$$" "$base/stderr.$$"
