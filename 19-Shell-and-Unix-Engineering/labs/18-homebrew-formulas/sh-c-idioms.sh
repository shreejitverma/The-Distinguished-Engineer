#!/bin/sh
# sh-c-idioms.sh: the two /bin/sh -c idioms Homebrew uses instead of building a command line.
#
# Usage:
#   sh-c-idioms.sh string-vs-argv WORKDIR   a program path with a space: `sh -c "$path"` splits it,
#                                           `sh -c 'exec "$1"' name "$path"` does not
#   sh-c-idioms.sh arg0                     the command_name operand of `sh -c` becomes $0
#   sh-c-idioms.sh runner DIR CMD [ARG...]  Sandbox.run_command: `cd "$1" && shift && exec "$@"` with DIR as $1
# The forms are the ones in Formula shell_output (Library/Homebrew/formula_assertions.rb) and
# Sandbox.run_command (Library/Homebrew/sandbox.rb).
# string-vs-argv writes only inside WORKDIR, which must exist; nothing is ever removed.
set -u

mode=${1-}
inner=${LAB_INNER_SH:-/bin/sh}

case $mode in
  string-vs-argv)
    work=${2-}
    [ -d "$work" ] || {
      echo "usage: sh-c-idioms.sh string-vs-argv WORKDIR" >&2
      exit 2
    }
    mkdir -p "$work/with space"
    printf '#!/bin/sh\necho prog-ran\n' >"$work/with space/prog"
    chmod +x "$work/with space/prog"
    path="$work/with space/prog"
    "$inner" -c "$path" >/dev/null 2>&1
    echo "string form status=$?"
    # shellcheck disable=SC2016 # the single-quoted code belongs to the inner shell
    "$inner" -c 'exec "$1"' shell_output "$path"
    echo "argv form status=$?"
    ;;
  arg0)
    # shellcheck disable=SC2016 # the single-quoted code belongs to the inner shell
    "$inner" -c 'printf "%s\n" "$0"' brew-sandbox-exec
    ;;
  runner)
    [ "$#" -ge 3 ] || {
      echo "usage: sh-c-idioms.sh runner DIR CMD [ARG...]" >&2
      exit 2
    }
    shift
    # shellcheck disable=SC2016 # the single-quoted code belongs to the inner shell
    "$inner" -c 'cd "$1" && shift && exec "$@"' brew-sandbox-exec "$@"
    ;;
  *)
    echo "sh-c-idioms.sh: unknown mode: ${mode:-<none>}" >&2
    exit 2
    ;;
esac
