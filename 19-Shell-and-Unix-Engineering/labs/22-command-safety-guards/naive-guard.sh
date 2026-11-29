#!/bin/sh
# naive-guard.sh: the two textbook guards that production incidents keep rediscovering.
# Usage: naive-guard.sh MODE COMMAND_STRING
#   prefix-allow    allowlist by prefix: a string that STARTS with a safe command is safe.
#   substring-deny  blocklist by substring: a string that CONTAINS a bad pattern is bad.
# Output matches guard.sh: "VERDICT<TAB>RULE".
if [ "$#" -ne 2 ]; then
  echo "usage: naive-guard.sh prefix-allow|substring-deny COMMAND_STRING" >&2
  exit 64
fi
case $1 in
  prefix-allow)
    case $2 in
      "ls"* | "cat "* | "echo "* | "git status"*) printf 'allow\tprefix\n' ;;
      *) printf 'ask\tno-prefix\n' ;;
    esac
    ;;
  substring-deny)
    case $2 in
      *"rm -rf"* | *"git push --force"* | *"--no-verify"*) printf 'deny\tsubstring\n' ;;
      *) printf 'allow\tno-substring\n' ;;
    esac
    ;;
  *)
    echo "naive-guard.sh: unknown mode: $1" >&2
    exit 64
    ;;
esac
