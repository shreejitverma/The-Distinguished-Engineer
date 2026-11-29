#!/bin/sh
# callnu.sh MODE PAYLOAD
# Calls the Nushell binary named by $NU (default: nu) with an untrusted PAYLOAD in one of three ways:
#   interp  the shell splices PAYLOAD into the Nushell source (the unsafe pattern)
#   env     PAYLOAD travels in the environment and the code reads $env.PAYLOAD
#   args    PAYLOAD travels as an argument after "--" to a `main` command defined in the code
set -eu
mode=$1
payload=$2
nu=${NU:-nu}
case $mode in
  interp)
    "$nu" -n -c "print \"hello $payload\""
    ;;
  env)
    # shellcheck disable=SC2016 # the dollar signs belong to Nushell source, not to this shell
    PAYLOAD=$payload "$nu" -n -c 'print $"hello ($env.PAYLOAD)"'
    ;;
  args)
    # shellcheck disable=SC2016 # the dollar signs belong to Nushell source, not to this shell
    "$nu" -n -c 'def main [who: string] { print $"hello ($who)" }' -- "$payload"
    ;;
  *)
    echo "usage: callnu.sh interp|env|args PAYLOAD" >&2
    exit 2
    ;;
esac
