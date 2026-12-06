#!/bin/sh
# wrapper.sh: print the wrapper script text that Homebrew generates for a formula.
#
# Usage:
#   wrapper.sh exec TARGET
#   wrapper.sh env TARGET [KEY=VALUE...]
#   wrapper.sh env-quoted TARGET [KEY=VALUE...]
#
# `exec` and `env` reproduce the text of Pathname#write_exec_script and
# Pathname#write_env_script (Library/Homebrew/extend/pathname.rb): the target and every value are
# interpolated into double quotes with no escaping.
# `env-quoted` is the hardened form: each value is single-quoted with the standard `'\''` escape.
# The shebang is `#!/bin/bash`; LAB_BASH overrides it so a matrix image that keeps bash elsewhere can run the result.
set -u

mode=${1-}
[ "$#" -ge 2 ] || {
  echo "usage: wrapper.sh exec|env|env-quoted TARGET [KEY=VALUE...]" >&2
  exit 2
}
target=$2
shift 2
shebang="#!${LAB_BASH:-/bin/bash}"

# sq: print $1 in single quotes, writing each embedded single quote as the four characters '\''.
sq() {
  escaped=$(printf '%s' "$1" | sed "s/'/'\\\\''/g")
  printf "'%s'" "$escaped"
}

case $mode in
  exec)
    printf '%s\n' "$shebang"
    printf 'exec "%s" "$@"\n' "$target"
    ;;
  env)
    printf '%s\n' "$shebang"
    for pair in ${1+"$@"}; do
      printf '%s="%s" ' "${pair%%=*}" "${pair#*=}"
    done
    printf 'exec "%s"  "$@"\n' "$target"
    ;;
  env-quoted)
    printf '%s\n' "$shebang"
    for pair in ${1+"$@"}; do
      value=$(sq "${pair#*=}")
      printf '%s=%s ' "${pair%%=*}" "$value"
    done
    quoted_target=$(sq "$target")
    printf 'exec %s "$@"\n' "$quoted_target"
    ;;
  *)
    echo "wrapper.sh: unknown mode: $mode" >&2
    exit 2
    ;;
esac
