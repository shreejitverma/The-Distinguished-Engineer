#!/bin/sh
# lint-gate.sh: the CI gate that ties the pieces together.
#   lint-gate.sh snapshot DIR            print a baseline for the scripts under DIR
#   lint-gate.sh check DIR BASELINE      fail on any finding the baseline does not already allow
# Steps: discover every shell script under DIR (find-scripts.sh all), run `$SHELLCHECK -f gcc` on all of them with paths relative to DIR,
# refuse to continue unless ShellCheck exited 0 or 1, then hand the findings to ratchet.sh.
# Exit 0 pass, 1 regression, 2 the gate itself failed (no scripts found, ShellCheck failed, bad usage); 2 is never a pass.
# SHELLCHECK names the linter command (default shellcheck). The sibling scripts run under LAB_SHELL when it is set, the matrix's lab-only hook.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
sc=${SHELLCHECK:-shellcheck}

# sibling SCRIPT ARG...: run a sibling script under the shell under test (LAB_SHELL may hold a command plus words), else by its shebang.
sibling() {
  script=$here/$1
  shift
  if [ -n "${LAB_SHELL-}" ]; then
    # shellcheck disable=SC2086,SC2248 # LAB_SHELL is a command plus optional words, split on purpose
    ${LAB_SHELL} "$script" ${1+"$@"}
  else
    "$script" ${1+"$@"}
  fi
}

[ "$#" -ge 2 ] || {
  printf 'usage: lint-gate.sh snapshot DIR | check DIR BASELINE\n' >&2
  exit 2
}
mode=$1
dir=$2
[ -d "$dir" ] || {
  printf 'lint-gate.sh: not a directory: %s\n' "$dir" >&2
  exit 2
}
baseline=${3-}
case $mode in
  snapshot) [ "$#" -eq 2 ] || exit 2 ;;
  check) [ "$#" -eq 3 ] || exit 2 ;;
  *)
    printf 'lint-gate.sh: unknown mode: %s\n' "$mode" >&2
    exit 2
    ;;
esac

case $baseline in
  '' | /*) ;;
  *) baseline=$PWD/$baseline ;;
esac

work=$(mktemp -d "${TMPDIR:-/tmp}/lint-gate.XXXXXX")
trap 'rm -rf "$work"' EXIT

# Relative paths make the baseline independent of where the repository is checked out.
cd "$dir"
# discovery is the union of "has a shell shebang" and "named *.sh"; the second set catches scripts that lack a shebang (ShellCheck reports SC2148)
for kind in all glob; do
  rc=0
  # shellcheck disable=SC2310 # the status is captured on purpose and handled on the next line
  sibling find-scripts.sh "$kind" . >"$work/$kind" || rc=$?
  [ "$rc" -eq 0 ] || {
    printf 'lint-gate: script discovery (%s) failed with status %s\n' "$kind" "$rc" >&2
    exit 2
  }
done
LC_ALL=C sort -u "$work/all" "$work/glob" >"$work/list"
set --
while IFS= read -r file; do
  set -- ${1+"$@"} "${file#./}"
done <"$work/list"
[ "$#" -gt 0 ] || {
  printf 'lint-gate: found 0 shell scripts under %s; a gate that checks nothing must not pass\n' "$dir" >&2
  exit 2
}
printf 'lint-gate: %d scripts\n' "$#" >&2

rc=0
"$sc" -f gcc -- "$@" >"$work/findings" || rc=$?
case $rc in
  0 | 1) ;;
  *)
    printf 'lint-gate: %s failed with status %s; refusing to treat that as "no findings"\n' "$sc" "$rc" >&2
    exit 2
    ;;
esac

case $mode in
  snapshot) sibling ratchet.sh snapshot "$work/findings" ;;
  check) sibling ratchet.sh check "$baseline" "$work/findings" ;;
  *) exit 2 ;;
esac
