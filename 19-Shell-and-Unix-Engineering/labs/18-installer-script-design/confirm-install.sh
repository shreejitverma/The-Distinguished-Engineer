#!/bin/sh
# Ask before installing, without ever reading standard input: under `curl | sh` standard input
# is the script itself, so a prompt must read the terminal.
#   confirm-install.sh [--yes]
# The answer comes from ${INSTALL_TTY:-/dev/tty}; tests point INSTALL_TTY at a file.
# Exit codes: 0 proceed, 1 declined, 2 usage error, 3 nowhere to ask and no --yes.

set -u

fail() {
  printf '%s\n' "$1" >&2
  exit "${2:-1}"
}

main() {
  assume_yes=no
  # ${1+"$@"}, not "$@": posh aborts on an empty "$@" under set -u (parameter not set).
  for arg in ${1+"$@"}; do
    case $arg in
      --yes | -y) assume_yes=yes ;;
      *) fail "usage: confirm-install.sh [--yes] (got: $arg)" 2 ;;
    esac
  done
  if [ "$assume_yes" = yes ]; then
    printf 'proceeding\n'
    return 0
  fi

  answers=${INSTALL_TTY:-/dev/tty}
  # Probe in a subshell: a failed redirection on exec ends only the subshell.
  if ! (exec <"$answers") 2>/dev/null; then
    fail 'no terminal to ask on; re-run with --yes' 3
  fi
  printf 'Install? [y/N] ' >&2
  answer=''
  IFS= read -r answer <"$answers" || answer=''
  case $answer in
    y | Y | yes | YES) printf 'proceeding\n' ;;
    *) fail 'declined' 1 ;;
  esac
}

main ${1+"$@"}
