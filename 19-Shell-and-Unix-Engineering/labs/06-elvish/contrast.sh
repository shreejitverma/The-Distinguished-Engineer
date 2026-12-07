#!/bin/sh
# contrast: the POSIX-shell behaviors that Elvish deliberately removes, each computed by the shell running it.
# Usage: contrast.sh split|glob|pipestatus|errexit|subshell|env
# Each probe prints key=value lines that a test compares per shell family.
# The Elvish side of every probe is in demo.elv; this file needs no Elvish.

unset IFS

probe_split() {
  # POSIX 2.6.5: an unquoted expansion is split into fields on IFS; Elvish never splits a value.
  f='a b  c'
  # shellcheck disable=SC2086,SC2248 # the unquoted expansion is the behavior under test
  set -- $f
  printf 'argc=%s\n' "$#"
}

probe_glob() {
  # POSIX 2.14.3: a pattern that matches nothing is left unchanged; Elvish raises an exception.
  # Run in an empty directory: the test makes one and changes into it.
  # shellcheck disable=SC2035 # the bare pattern is the behavior under test
  set -- nomatch*
  printf 'argc=%s first=%s\n' "$#" "$1"
}

probe_pipestatus() {
  # POSIX 2.9.2: a pipeline's status is its last command's, unless pipefail is on.
  /bin/sh -c 'exit 3' | cat >/dev/null
  printf 'plain=%s\n' "$?"
  # shellcheck disable=SC3040 # pipefail is POSIX.1-2024 but not in every shell, so it is feature-detected
  if (set -o pipefail) 2>/dev/null; then
    # shellcheck disable=SC3040 # same detection as above
    set -o pipefail
    /bin/sh -c 'exit 3' | cat >/dev/null
    printf 'pipefail=%s\n' "$?"
  else
    printf 'pipefail=unsupported\n'
  fi
}

probe_errexit() {
  # POSIX 2.15 set -e: ignored in an if condition, so f runs to the end; a bare call stops at false.
  set -e
  f() {
    false
    echo reached-in-if
  }
  # shellcheck disable=SC2310 # the probe demonstrates that errexit is suppressed in an if condition
  if f; then :; fi
  echo after-if
  g() {
    false
    echo reached-bare
  }
  g
  echo not-reached
}

probe_subshell() {
  # POSIX 2.13: command substitution and the first stage of a pipeline are subshell environments.
  x=1
  # shellcheck disable=SC2034,SC2030 # the assignment inside $( ) is meant to be lost
  y=$(x=2)
  # shellcheck disable=SC2031 # reading x after the subshell is the test
  printf 'cmdsub-x=%s\n' "$x"
  before=$PWD
  # shellcheck disable=SC2034 # y only receives the output
  y=$(cd / && pwd)
  if [ "$PWD" = "$before" ]; then
    printf 'cmdsub-cwd=kept\n'
  else
    printf 'cmdsub-cwd=changed\n'
  fi
  # shellcheck disable=SC2030 # the first pipeline stage is a subshell, which is the test
  { x=3; } | cat >/dev/null
  # shellcheck disable=SC2031 # reading x after the pipeline is the test
  printf 'pipe-first-x=%s\n' "$x"
}

probe_env() {
  # POSIX 2.5.3: an imported environment variable is a shell variable, and exporting is sticky.
  printf 'imported=%s\n' "${LABIMPORTED-unset}"
  export LABEXPORTED=first
  LABEXPORTED=second
  # shellcheck disable=SC2034 # deliberately not exported: the child must not see it
  LABPLAIN=plain
  # shellcheck disable=SC2016 # the child shell expands these
  /bin/sh -c 'printf "child-exported=%s child-plain=[%s]\n" "$LABEXPORTED" "$LABPLAIN"'
}

case ${1-} in
  split) probe_split ;;
  glob) probe_glob ;;
  pipestatus) probe_pipestatus ;;
  errexit) probe_errexit ;;
  subshell) probe_subshell ;;
  env) probe_env ;;
  *)
    echo "usage: contrast.sh split|glob|pipestatus|errexit|subshell|env" >&2
    exit 64
    ;;
esac
